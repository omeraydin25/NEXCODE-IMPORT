# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.organization.artifactRegistryTrial', :saas, feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:owner) { create(:organization_owner, organization: organization).user }
  let_it_be(:member) { create(:organization_user, organization: organization).user }
  let_it_be(:admin) { create(:admin) }

  let(:current_user) { owner }
  let(:cdot_status) do
    Gitlab::SubscriptionPortal::ProductTrialResponse.new(
      state: :trial,
      trial_expires_at: Time.utc(2026, 12, 19, 23, 59, 59),
      credits_remaining: 120.0,
      credits_total: 300.0,
      offer_duration_days: 30,
      offer_credits: 300.0
    )
  end

  let(:query) do
    graphql_query_for(:organization, { id: organization.to_global_id.to_s }, <<~FIELDS)
      artifactRegistryTrial {
        state notEligibleReason expiresOn credits { remaining total } offer { durationDays initialCredits }
      }
    FIELDS
  end

  let(:trial_data) { graphql_data_at(:organization, :artifact_registry_trial) }

  before do
    allow(Gitlab::SubscriptionPortal::Client).to receive(:product_trial).and_return(cdot_status)
  end

  it 'returns the active trial of the billing anchor group' do
    post_graphql(query, current_user: current_user)

    expect(trial_data).to eq(
      'state' => 'ACTIVE',
      'notEligibleReason' => nil,
      'expiresOn' => '2026-12-19',
      'credits' => { 'remaining' => 120.0, 'total' => 300.0 },
      'offer' => nil
    )
    expect(Gitlab::SubscriptionPortal::Client).to have_received(:product_trial)
      .with(hash_including(trial_type: :artifact_registry, namespace_id: group.id))
  end

  context 'when the organization can start a trial' do
    let(:cdot_status) do
      Gitlab::SubscriptionPortal::ProductTrialResponse.new(
        state: :trial_eligible, offer_duration_days: 30, offer_credits: 300.0
      )
    end

    it 'returns the offer and no credits' do
      post_graphql(query, current_user: current_user)

      expect(trial_data).to eq(
        'state' => 'ELIGIBLE',
        'notEligibleReason' => nil,
        'expiresOn' => nil,
        'credits' => nil,
        'offer' => { 'durationDays' => 30, 'initialCredits' => 300.0 }
      )
    end

    context 'when CustomersDot omits the offer credits' do
      let(:cdot_status) do
        Gitlab::SubscriptionPortal::ProductTrialResponse.new(state: :trial_eligible, offer_duration_days: 30)
      end

      it 'returns no offer' do
        post_graphql(query, current_user: current_user)

        expect(trial_data).to include('state' => 'ELIGIBLE', 'offer' => nil)
      end
    end
  end

  describe 'state' do
    where(:cdot_state, :credits_remaining, :expected_state, :expected_reason) do
      :trial      | 10.0 | 'ACTIVE'       | nil
      :trial      | 0.0  | 'ENDED'        | nil
      :expired    | 10.0 | 'ENDED'        | nil
      :ineligible | nil  | 'NOT_ELIGIBLE' | 'NOT_OFFERED'
    end

    with_them do
      let(:cdot_status) do
        Gitlab::SubscriptionPortal::ProductTrialResponse.new(
          state: cdot_state, credits_remaining: credits_remaining, offer_duration_days: 30, offer_credits: 300.0
        )
      end

      it 'maps the CustomersDot state and hides the offer' do
        post_graphql(query, current_user: current_user)

        expect(trial_data).to include(
          'state' => expected_state, 'notEligibleReason' => expected_reason, 'offer' => nil
        )
      end
    end
  end

  context 'when the organization has no top-level group' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:owner) { create(:organization_owner, organization: organization).user }

    it 'is not eligible without calling CustomersDot' do
      post_graphql(query, current_user: current_user)

      expect(trial_data).to include('state' => 'NOT_ELIGIBLE', 'notEligibleReason' => 'NO_TOP_LEVEL_GROUP')
      expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
    end
  end

  context 'on GitLab Self-Managed', saas: false do
    before do
      stub_saas_features(gitlab_com_subscriptions: false)
      create_current_license(cloud_licensing_enabled: true)
      stub_application_setting(uuid: 'instance-uuid')
    end

    it 'reads the instance trial and hides credits from an owner who is not an administrator' do
      post_graphql(query, current_user: owner)

      expect(trial_data).to include('state' => 'ACTIVE', 'expiresOn' => '2026-12-19', 'credits' => nil)
      expect(Gitlab::SubscriptionPortal::Client).to have_received(:product_trial)
        .with(hash_including(trial_type: :artifact_registry, instance_id: 'instance-uuid'))
    end

    it 'shows credits to an administrator', :enable_admin_mode do
      post_graphql(query, current_user: admin)

      expect(trial_data['credits']).to eq('remaining' => 120.0, 'total' => 300.0)
    end

    context 'when the instance has no license' do
      before do
        License.current.destroy!
      end

      it 'returns null without an error or a CustomersDot call', :aggregate_failures do
        post_graphql(query, current_user: owner)

        expect(graphql_errors).to be_nil
        expect(trial_data).to be_nil
        expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
      end
    end
  end

  context 'when the organization has several top-level groups' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:owner) { create(:organization_owner, organization: organization).user }

    before_all do
      create_list(:group, 2, organization: organization)
    end

    it 'is not eligible without calling CustomersDot' do
      post_graphql(query, current_user: current_user)

      expect(trial_data).to include('state' => 'NOT_ELIGIBLE', 'notEligibleReason' => 'MULTIPLE_TOP_LEVEL_GROUPS')
      expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
    end
  end

  context 'when CustomersDot fails' do
    before do
      allow(Gitlab::SubscriptionPortal::Client).to receive(:product_trial)
        .and_raise(Gitlab::SubscriptionPortal::ProductTrialResponse::UnavailableError, 'down')
    end

    it 'returns null' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(trial_data).to be_nil
    end
  end

  describe 'who can read the trial' do
    where(:user, :readable) do
      ref(:owner)  | true
      ref(:admin)  | true
      ref(:member) | false
      nil          | false
    end

    with_them do
      let(:current_user) { user }

      it 'returns the trial only to owners and administrators', :enable_admin_mode do
        post_graphql(query, current_user: current_user)

        expect(trial_data.present?).to eq(readable)
      end
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:read_artifact_registry_trial, :read_organization] do
    let(:user) { owner }
    let(:boundary_object) { :instance }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  end

  context 'when the artifact_registry_trial flag is disabled' do
    before do
      stub_feature_flags(artifact_registry_trial: false)
    end

    it 'returns null without calling CustomersDot' do
      post_graphql(query, current_user: current_user)

      expect(trial_data).to be_nil
      expect(Gitlab::SubscriptionPortal::Client).not_to have_received(:product_trial)
    end
  end

  context 'when the artifact_registry_ui flag is disabled' do
    before do
      stub_feature_flags(artifact_registry_ui: false)
    end

    it 'returns null' do
      post_graphql(query, current_user: current_user)

      expect(trial_data).to be_nil
    end
  end
end
