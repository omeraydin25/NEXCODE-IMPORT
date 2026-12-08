# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying workforceSyncStatus on a group', feature_category: :value_stream_management do
  include GraphqlHelpers

  let_it_be(:owner) { create(:user) }
  let_it_be(:group) { create(:group, owners: owner) }
  let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }

  let(:current_user) { owner }
  let(:queried_group) { group }
  let(:fields) { 'status lastSuccessfulSyncAt matchedCount unmatchedCount' }
  let(:query) do
    graphql_query_for(
      :group, { fullPath: queried_group.full_path }, query_graphql_field(:workforceSyncStatus, {}, fields)
    )
  end

  subject(:status) do
    post_graphql(query, current_user: current_user)

    graphql_data_at(:group, :workforce_sync_status)
  end

  before do
    stub_licensed_features(workforce_hierarchies: true)
    stub_saas_features(workforce_hierarchies: true)
  end

  it 'reports a tenant that has never synced' do
    expect(status).to eq(
      'status' => 'NEVER_RUN',
      'lastSuccessfulSyncAt' => nil,
      'matchedCount' => 0,
      'unmatchedCount' => 0
    )
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', %i[read_group read_workforce_sync] do
    let(:user) { owner }
    let(:boundary_object) { group }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  end

  context 'when the tenant has synced' do
    let_it_be(:synced_at) { Time.zone.parse('2026-11-20 08:00:00 UTC') }
    let_it_be_with_reload(:hierarchy) do
      create(:workforce_hierarchy, group: group, integration: integration, last_sync_status: :success,
        last_successful_sync_at: synced_at)
    end

    let_it_be(:matched_people) { create_list(:workforce_person, 2, :matched, hierarchy: hierarchy) }
    let_it_be(:unmatched_person) { create(:workforce_person, hierarchy: hierarchy) }
    let_it_be(:other_tenant_person) { create(:workforce_person, :matched) }

    it 'returns the result of the latest sync and the people counts of the tenant' do
      expect(status).to include(
        'status' => 'SUCCESS',
        'lastSuccessfulSyncAt' => synced_at.iso8601,
        'matchedCount' => 2,
        'unmatchedCount' => 1
      )
    end

    context 'when the latest sync failed' do
      before do
        hierarchy.update!(last_sync_status: :failed, last_sync_failure_reason: :source_failed)
      end

      it 'keeps the time of the latest successful sync' do
        expect(status).to include('status' => 'FAILED', 'lastSuccessfulSyncAt' => synced_at.iso8601)
      end
    end
  end

  context 'when several groups are queried' do
    let(:fields) { 'status matchedCount unmatchedCount' }
    let(:query) do
      graphql_query_for(
        :groups, { owned_only: true },
        query_graphql_field(:nodes, {}, "fullPath #{query_graphql_field(:workforceSyncStatus, {}, fields)}")
      )
    end

    def create_tenant
      create(:group_with_plan, plan: :ultimate_plan).tap { |tenant| tenant.add_owner(owner) }
    end

    def create_synced_tenant
      create_tenant.tap do |tenant|
        hierarchy = create(:workforce_hierarchy, group: tenant, last_sync_status: :success)
        create(:workforce_person, :matched, hierarchy: hierarchy)
        create(:workforce_person, hierarchy: hierarchy)
      end
    end

    # GitLab.com reads the license from the plan of each group, so the plan checks are on.
    it 'returns the status of each group without more queries for more groups',
      :request_store, :saas_gitlab_com_subscriptions do
      stub_ee_application_setting(should_check_namespace_plan: true)
      stub_licensed_features(workforce_hierarchies: true, custom_roles: true)
      create(:gitlab_subscription, :ultimate, namespace: group)
      create_synced_tenant
      post_graphql(query, current_user: owner) # warms the caches that only the first request fills
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: owner) }
      tenants = Array.new(2) { create_tenant }.each { |tenant| create(:workday_integration, group: tenant) }
      tenants << create_synced_tenant

      expect { post_graphql(query, current_user: owner) }.not_to exceed_query_limit(control)
      expect(graphql_data_at(:groups, :nodes).pluck('workforceSyncStatus')).to include(
        { 'status' => 'SUCCESS', 'matchedCount' => 1, 'unmatchedCount' => 1 },
        { 'status' => 'NEVER_RUN', 'matchedCount' => 0, 'unmatchedCount' => 0 }
      )
    end
  end

  context 'when the integration is inactive' do
    before do
      integration.update!(active: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the group has no Workday integration' do
    let_it_be(:queried_group) { create(:group, owners: owner) }

    it { is_expected.to be_nil }
  end

  context 'when the user cannot update the integrations of the group' do
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }

    let(:current_user) { maintainer }

    it { is_expected.to be_nil }
  end

  context 'when the user is anonymous' do
    let(:current_user) { nil }

    it { is_expected.to be_nil }
  end

  context 'when workforce hierarchies are not licensed' do
    before do
      stub_licensed_features(workforce_hierarchies: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when not on GitLab.com' do
    before do
      stub_saas_features(workforce_hierarchies: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the Workday integration feature flag is disabled' do
    before do
      stub_feature_flags(workday_integration: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the group is a subgroup of the tenant' do
    let_it_be(:queried_group) { create(:group, parent: group) }

    it { is_expected.to be_nil }
  end
end
