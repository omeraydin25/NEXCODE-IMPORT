# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the virtual registries cleanup policy of a group', feature_category: :virtual_registry do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:user) { create(:user, owner_of: group) }
  let_it_be(:policy) do
    create(:virtual_registries_cleanup_policy, group: group, cadence: 14,
      last_run_detailed_metrics: {
        'maven' => { 'deleted_entries_count' => 2, 'deleted_size' => 30 },
        'container' => { 'deleted_entries_count' => 1, 'deleted_size' => 10 }
      })
  end

  let(:query) do
    <<~GRAPHQL
      {
        group(fullPath: "#{group.full_path}") {
          virtualRegistriesCleanupPolicy {
            cadence
            lastRunDetailedMetrics {
              maven { deletedEntriesCount deletedSize }
              container { deletedEntriesCount deletedSize }
            }
          }
        }
      }
    GRAPHQL
  end

  let(:boundary_object) { group }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before do
    stub_licensed_features(packages_virtual_registry: true)
    allow(::VirtualRegistries::Packages::Maven).to receive(:feature_enabled?).and_return(true)
  end

  it 'returns the cleanup policy with its last run metrics' do
    post_graphql(query, current_user: user)

    expect(graphql_data_at(:group, :virtualRegistriesCleanupPolicy)).to eq(
      'cadence' => 14,
      'lastRunDetailedMetrics' => {
        'maven' => { 'deletedEntriesCount' => 2, 'deletedSize' => '30' },
        'container' => { 'deletedEntriesCount' => 1, 'deletedSize' => '10' }
      }
    )
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:read_group, :read_virtual_registry_cleanup_policy]

  it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
    let(:parent_data_path) { %i[group] }
    let(:field_data_path) { %i[group virtualRegistriesCleanupPolicy] }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    [:read_group, :read_virtual_registry_cleanup_policy] do
    let(:skipped_data_path) { %i[group virtualRegistriesCleanupPolicy lastRunDetailedMetrics] }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    [:read_group, :read_virtual_registry_cleanup_policy] do
    let(:skipped_data_path) { %i[group virtualRegistriesCleanupPolicy lastRunDetailedMetrics maven] }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
    [:read_group, :read_virtual_registry_cleanup_policy] do
    let(:skipped_data_path) { %i[group virtualRegistriesCleanupPolicy lastRunDetailedMetrics container] }
  end
end
