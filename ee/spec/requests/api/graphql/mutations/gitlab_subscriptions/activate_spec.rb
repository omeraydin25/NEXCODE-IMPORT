# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Activate a subscription', feature_category: :subscription_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:admin) }
  let_it_be(:license_key) { build(:gitlab_license).export }

  let(:activation_code) { 'activation_code' }
  let(:mutation) do
    graphql_mutation(:gitlab_subscription_activate, { activation_code: activation_code })
  end

  let!(:application_setting) do
    stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
    Gitlab::CurrentSettings.current_application_settings
  end

  let(:future_subscriptions) { [] }
  let(:remote_response) do
    {
      success: true,
      data: {
        'data' => {
          'cloudActivationActivate' => {
            'licenseKey' => license_key,
            'errors' => [],
            'futureSubscriptions' => future_subscriptions
          }
        }
      }
    }
  end

  let(:unique_instance_id) { 'unique_instance_identifier' }

  before do
    allow(Gitlab::GlobalAnonymousId).to receive(:instance_uuid).and_return(unique_instance_id)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :update_gitlab_subscription do
    let(:user) { current_user }
    let(:boundary_object) { :instance }
    let(:mutation) { graphql_mutation(:gitlab_subscription_activate, { activation_code: activation_code }, 'errors') }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }

    before do
      allow(Gitlab::SubscriptionPortal::Client)
        .to receive(:execute_graphql_query)
        .and_return(remote_response)
    end
  end

  context 'with a granular token' do
    let(:future_subscriptions) { [{ 'cloudLicenseEnabled' => true, 'plan' => 'ultimate' }] }
    let(:mutation) do
      graphql_mutation(:gitlab_subscription_activate, { activation_code: activation_code }, fields)
    end

    before do
      allow(Gitlab::SubscriptionPortal::Client)
        .to receive(:execute_graphql_query)
        .and_return(remote_response)
    end

    def activate_with(permissions)
      pat = create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(:instance),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
        end)

      post_graphql_mutation(mutation, token: { personal_access_token: pat })
    end

    context 'when the token can also read licenses' do
      let(:fields) { 'errors license { id } futureSubscriptions { plan }' }

      it 'returns the license and the future subscriptions', :aggregate_failures do
        activate_with([:update_gitlab_subscription, :read_license])

        mutation_response = graphql_mutation_response(:gitlab_subscription_activate)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['license']['id']).to eq(license_params(License.last)['id'])
        expect(mutation_response['futureSubscriptions']).to eq([{ 'plan' => 'ultimate' }])
      end
    end

    context 'when the token cannot read licenses' do
      let(:fields) { 'errors license { id }' }

      it 'activates the subscription without returning the license', :aggregate_failures do
        activate_with([:update_gitlab_subscription])

        mutation_response = graphql_mutation_response(:gitlab_subscription_activate)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['errors']).to be_empty
        expect(mutation_response['license']).to be_nil
        expect(License.last.data).to eq(license_key)
      end
    end
  end

  it 'persists license key' do
    expect(Gitlab::SubscriptionPortal::Client)
      .to receive(:execute_graphql_query)
      .with({
        query: an_instance_of(String),
        variables: {
          activationCode: activation_code,
          automated: false,
          instanceIdentifier: application_setting.uuid,
          uniqueInstanceId: unique_instance_id,
          gitlabVersion: Gitlab::VERSION,
          hostname: Gitlab.config.gitlab.host
        }
      })
      .and_return(remote_response)

    post_graphql_mutation(mutation, current_user: current_user)

    mutation_response = graphql_mutation_response(:gitlab_subscription_activate)
    created_license = License.last

    expect(response).to have_gitlab_http_status(:success)
    expect(mutation_response['errors']).to be_empty
    expect(mutation_response['license']).to eq(license_params(created_license))
    expect(mutation_response['futureSubscriptions']).to eq([])
    expect(created_license.data).to eq(license_key)
  end

  context 'when there are future subscriptions' do
    let_it_be(:future_date) { 4.days.from_now.to_date }

    let(:future_subscriptions) do
      [
        {
          'cloudLicenseEnabled' => true,
          'offlineCloudLicenseEnabled' => false,
          'plan' => 'ultimate',
          'name' => 'User Example',
          'company' => 'Example Inc',
          'email' => 'user@example.com',
          'startsAt' => future_date.to_s,
          'expiresAt' => (future_date + 1.year).to_s,
          'usersInLicenseCount' => 10
        }
      ]
    end

    it 'persists license key and stores future subscriptions' do
      expect(Gitlab::SubscriptionPortal::Client)
        .to receive(:execute_graphql_query)
        .with({
          query: an_instance_of(String),
          variables: {
            activationCode: activation_code,
            automated: false,
            instanceIdentifier: application_setting.uuid,
            uniqueInstanceId: unique_instance_id,
            gitlabVersion: Gitlab::VERSION,
            hostname: Gitlab.config.gitlab.host
          }
        })
        .and_return(remote_response)

      post_graphql_mutation(mutation, current_user: current_user)

      mutation_response = graphql_mutation_response(:gitlab_subscription_activate)
      created_license = License.last
      stored_future_subscriptions = Gitlab::CurrentSettings.current_application_settings.future_subscriptions

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
      expect(mutation_response['license']).to eq(license_params(created_license))
      expect(mutation_response['futureSubscriptions']).to eq(
        [
          {
            'type' => 'online_cloud',
            'plan' => 'ultimate',
            'name' => 'User Example',
            'company' => 'Example Inc',
            'email' => 'user@example.com',
            'startsAt' => future_date.to_s,
            'expiresAt' => (future_date + 1.year).to_s,
            'usersInLicenseCount' => 10
          }
        ]
      )
      expect(created_license.data).to eq(license_key)
      expect(stored_future_subscriptions).to eq(
        [
          {
            'cloud_license_enabled' => true,
            'offline_cloud_license_enabled' => false,
            'plan' => 'ultimate',
            'name' => 'User Example',
            'company' => 'Example Inc',
            'email' => 'user@example.com',
            'starts_at' => future_date.to_s,
            'expires_at' => (future_date + 1.year).to_s,
            'users_in_license_count' => 10
          }
        ]
      )
    end
  end

  def license_params(created_license)
    {
      'id' => "gid://gitlab/License/#{created_license.id}",
      'type' => License::LEGACY_LICENSE_TYPE,
      'plan' => created_license.plan,
      'name' => created_license.licensee_name,
      'email' => created_license.licensee_email,
      'company' => created_license.licensee_company,
      'startsAt' => created_license.starts_at.to_s,
      'expiresAt' => created_license.expires_at.to_s,
      'blockChangesAt' => created_license.block_changes_at.to_s,
      'activatedAt' => created_license.activated_at.to_date.to_s,
      'createdAt' => created_license.created_at.to_date.to_s,
      'lastSync' => created_license.last_synced_at.iso8601,
      'usersInLicenseCount' => nil,
      'billableUsersCount' => 1,
      'maximumUserCount' => 1,
      'usersOverLicenseCount' => 0,
      'trial' => nil,
      'hasGitlabCreditsAddOn' => false,
      'subscriptionName' => created_license.subscription_name
    }
  end
end
