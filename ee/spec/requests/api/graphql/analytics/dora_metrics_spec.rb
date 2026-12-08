# frozen_string_literal: true

require 'spec_helper'

RSpec.describe '(Group|Project|Organization).analytics.doraMetrics (aggregation engine)',
  :click_house, time_travel_to: '2026-01-30',
  feature_category: :dora_metrics do
  include GraphqlHelpers
  include ClickHouseHelpers

  let_it_be(:organization) { create(:organization, :public) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:other_group) { create(:group, organization: organization) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:subgroup_project) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project, group: other_group) }
  let_it_be(:current_user) { create(:user, organization: organization, reporter_of: [group, other_group]) }
  let_it_be(:guest) { create(:user, organization: organization, guest_of: [group, other_group]) }

  let(:environments_data) do
    [
      { id: 1, project: project, tier: Environment.tiers[:production] },
      { id: 2, project: subgroup_project, tier: Environment.tiers[:production] },
      { id: 3, project: other_project, tier: Environment.tiers[:production] },
      { id: 4, project: project, tier: Environment.tiers[:staging] }
    ]
  end

  let(:daily_metrics_data) do
    [
      { id: 1, environment_id: 1, project: project, deployment_frequency: 2, date: 10.days.ago.to_date },
      { id: 2, environment_id: 1, project: project, deployment_frequency: 3, date: 5.days.ago.to_date },
      { id: 3, environment_id: 2, project: subgroup_project, deployment_frequency: 4, date: 5.days.ago.to_date },
      { id: 4, environment_id: 3, project: other_project, deployment_frequency: 7, date: 5.days.ago.to_date },
      { id: 5, environment_id: 4, project: project, deployment_frequency: 6, date: 5.days.ago.to_date }
    ]
  end

  let(:query) do
    <<~QUERY
      query {
        #{resource_query} {
          analytics {
            doraMetrics#{scope_arguments.present? ? "(#{scope_arguments})" : ''} {
              aggregated {
                nodes {
                  #{metric_fields}
                }
              }
            }
          }
        }
      }
    QUERY
  end

  let(:scope_arguments) { nil }
  let(:metric_fields) { 'totalCount deploymentCountSum' }

  before do
    stub_feature_flags(aggregation_engine_request_limits: false)
    stub_licensed_features(dora4_analytics: true)
    allow(Gitlab::ClickHouse).to receive_messages(globally_enabled_for_analytics?: true, siphon_enabled?: true)

    clickhouse_fixture(:siphon_environments, environments_data.map do |row|
      row.reverse_merge(
        project_id: row[:project].id,
        name: "environment-#{row[:id]}",
        slug: "environment-#{row[:id]}",
        traversal_path: row[:project].project_namespace.traversal_path(with_organization: true).to_s,
        _siphon_replicated_at: 10.days.ago,
        _siphon_deleted: false
      ).except(:project)
    end)

    clickhouse_fixture(:siphon_dora_daily_metrics, daily_metrics_data.map do |row|
      row.reverse_merge(
        traversal_path: row[:project].project_namespace.traversal_path(with_organization: true).to_s,
        project_id: row[:project].id,
        _siphon_replicated_at: row[:date],
        _siphon_deleted: false
      ).except(:project)
    end)
  end

  def full_paths_argument(*records)
    "[#{records.map { |record| "\"#{record.full_path}\"" }.join(', ')}]"
  end

  def aggregated_nodes
    graphql_data.dig(query_type, 'analytics', 'doraMetrics', 'aggregated', 'nodes')
  end

  shared_examples 'a DORA metrics query' do
    it 'aggregates the daily metrics of the source', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(aggregated_nodes).to eq([expected_node])
    end

    it 'reports the requested sources as inaccessible for guest' do
      post_graphql(query, current_user: guest)

      expect(graphql_errors).to match(
        [hash_including('message' => "The following sources are not accessible: #{inaccessible_source.full_path}")]
      )
    end

    it 'reports the requested sources as inaccessible when dora4_analytics is not licensed' do
      stub_licensed_features(dora4_analytics: false)

      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to match(
        [hash_including('message' => "The following sources are not accessible: #{inaccessible_source.full_path}")]
      )
    end

    it_behaves_like 'a Siphon-dependent aggregation engine' do
      let(:siphon_query) { query }
    end
  end

  shared_examples 'a DORA metrics field checking granular tokens' do |boundary_read|
    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_dora_metric, boundary_read] do
      let(:user) { current_user }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_dora_metric, boundary_read] do
      let(:user) { current_user }
      let(:skipped_data_path) { [query_type.to_sym, :analytics, :doraMetrics, :aggregated, :nodes] }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', boundary_read do
      let(:user) { current_user }
      let(:parent_data_path) { [query_type.to_sym, :analytics] }
      let(:field_data_path) { [query_type.to_sym, :analytics, :doraMetrics] }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end
  end

  context 'for group' do
    let(:query_type) { 'group' }
    let(:resource_query) { %(group(fullPath: "#{group.full_path}")) }
    let(:boundary_object) { group }
    let(:inaccessible_source) { group }
    let(:expected_node) { { 'totalCount' => 3, 'deploymentCountSum' => 9 } }

    it_behaves_like 'a DORA metrics query'
    it_behaves_like 'a DORA metrics field checking granular tokens', :read_group

    context 'when grouping by project' do
      let(:metric_fields) { 'dimensions { project { fullPath } } deploymentCountSum' }

      it 'includes the projects of subgroups', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to contain_exactly(
          { 'dimensions' => { 'project' => { 'fullPath' => project.full_path } }, 'deploymentCountSum' => 5 },
          { 'dimensions' => { 'project' => { 'fullPath' => subgroup_project.full_path } }, 'deploymentCountSum' => 4 }
        )
      end
    end

    context 'with a date filter' do
      let(:scope_arguments) { 'dateFrom: "2026-01-16", dateTo: "2026-01-25"' }
      let(:metric_fields) { 'deploymentFrequency' }

      it 'divides the deployments by the days in the date filter', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to eq([{ 'deploymentFrequency' => 0.9 }])
      end
    end

    context 'with environment tiers' do
      it 'counts only production environments by default', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to eq([expected_node])
      end

      context 'when environmentTier is set' do
        let(:scope_arguments) { 'environmentTier: ["production", "staging"]' }

        it 'counts the requested tiers', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(aggregated_nodes).to eq([{ 'totalCount' => 4, 'deploymentCountSum' => 15 }])
        end
      end
    end
  end

  context 'for project' do
    let(:query_type) { 'project' }
    let(:resource_query) { %(project(fullPath: "#{project.full_path}")) }
    let(:boundary_object) { project }
    let(:inaccessible_source) { project }
    let(:expected_node) { { 'totalCount' => 2, 'deploymentCountSum' => 5 } }

    it_behaves_like 'a DORA metrics query'
    it_behaves_like 'a DORA metrics field checking granular tokens', :read_project
  end

  context 'for organization' do
    let(:query_type) { 'organization' }
    let(:resource_query) { %(organization(id: "#{organization.to_global_id}")) }
    let(:scope_arguments) { %(descendantsScope: { groupFullPaths: #{full_paths_argument(group)} }) }
    let(:inaccessible_source) { group }
    let(:expected_node) { { 'totalCount' => 3, 'deploymentCountSum' => 9 } }
    let(:everything) { [{ 'totalCount' => 4, 'deploymentCountSum' => 16 }] }

    it_behaves_like 'a DORA metrics query'

    context 'when requesting multiple groups' do
      let(:scope_arguments) { %(descendantsScope: { groupFullPaths: #{full_paths_argument(group, other_group)} }) }

      it 'aggregates data across the requested groups', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to eq(everything)
      end
    end

    context 'when requesting a mix of groups and projects' do
      let(:scope_arguments) do
        %(descendantsScope: {
          groupFullPaths: #{full_paths_argument(group)}
          projectFullPaths: #{full_paths_argument(other_project)}
        })
      end

      it 'aggregates data from both the group and the project', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to eq(everything)
      end
    end

    context 'when no sources are requested' do
      let_it_be(:organization_owner) do
        create(:user).tap { |user| create(:organization_user, :owner, organization: organization, user: user) }
      end

      let(:scope_arguments) { nil }

      it 'aggregates the whole organization for an organization owner', :aggregate_failures do
        post_graphql(query, current_user: organization_owner)

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to eq(everything)
      end

      it 'aggregates the top-level groups of other users', :aggregate_failures do
        post_graphql(query, current_user: create(:user, reporter_of: group))

        expect(graphql_errors).to be_nil
        expect(aggregated_nodes).to eq([expected_node])
      end

      it 'reports no accessible groups to users who cannot read the analytics' do
        post_graphql(query, current_user: guest)

        expect_graphql_errors_to_include(/No top-level groups with accessible analytics found/)
      end

      context 'when on GitLab.com', :saas do
        it 'aggregates the top-level groups of the user', :aggregate_failures do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(aggregated_nodes).to eq(everything)
        end

        it 'does not aggregate the whole organization for an organization owner' do
          post_graphql(query, current_user: organization_owner)

          expect_graphql_errors_to_include(/No top-level groups with accessible analytics found/)
        end
      end
    end
  end
end
