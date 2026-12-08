# frozen_string_literal: true

require 'spec_helper'

RSpec.describe '(Group|Project|Organization).analytics.deployments (aggregation engine)',
  :click_house, time_travel_to: '2026-01-30',
  feature_category: :dora_metrics do
  include GraphqlHelpers
  include ClickHouseHelpers

  let_it_be(:organization) { create(:organization, :public) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:group2) { create(:group, organization: organization) }
  let_it_be(:project1) { create(:project, group: group) }
  let_it_be(:project2) { create(:project, group: group2) }
  let_it_be(:current_user) { create(:user, organization: organization, reporter_of: [group, group2]) }
  let_it_be(:guest) { create(:user, guest_of: [group, group2]) }
  let_it_be(:environment1) { create(:environment, project: project1) }
  let_it_be(:environment2) { create(:environment, project: project1) }
  let_it_be(:user1) { create(:user) }
  let_it_be(:user2) { create(:user) }

  let(:deployments_data) do
    [
      { id: 1, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
        user_id: user1.id, created_at: 100.days.ago, finished_at: 100.days.ago, project: project1 },
      { id: 2, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
        user_id: user1.id, created_at: 50.days.ago, finished_at: 50.days.ago, project: project1 },
      { id: 3, ref: 'main', status: ::Deployment.statuses[:failed], environment_id: environment1.id,
        user_id: user1.id, created_at: 15.days.ago, finished_at: 15.days.ago, project: project1 },
      { id: 4, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
        user_id: user2.id, created_at: 12.days.ago, finished_at: 12.days.ago, project: project1 },
      { id: 5, ref: 'develop', status: ::Deployment.statuses[:canceled], environment_id: environment2.id,
        user_id: user2.id, created_at: 8.days.ago, finished_at: 8.days.ago, project: project1 },
      # deployment with no user
      { id: 6, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
        user_id: nil, created_at: 8.days.ago, finished_at: 8.days.ago, project: project1 },
      # group2 scope
      { id: 7, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
        user_id: user1.id, created_at: 8.days.ago, finished_at: 8.days.ago, project: project2 }
    ]
  end

  let(:access_query) do
    <<~QUERY
      query {
        #{resource_query} {
          analytics {
            deployments#{field_arguments} {
              aggregated {
                nodes { totalCount }
              }
            }
          }
        }
      }
    QUERY
  end

  before do
    stub_feature_flags(aggregation_engine_request_limits: false)
    stub_licensed_features(dora4_analytics: true)
    allow(Gitlab::ClickHouse).to receive_messages(globally_enabled_for_analytics?: true, siphon_enabled?: true)

    rows = deployments_data.map do |d|
      {
        id: d[:id],
        iid: d[:id],
        project_id: d[:project].id,
        environment_id: d[:environment_id],
        ref: d[:ref],
        tag: false,
        sha: 'abc123',
        user_id: d[:user_id],
        status: d[:status],
        finished_at: d[:finished_at],
        created_at: d[:created_at],
        updated_at: d[:created_at],
        traversal_path: d[:project].project_namespace.traversal_path(with_organization: true).to_s,
        _siphon_replicated_at: d[:created_at],
        _siphon_deleted: false
      }
    end

    clickhouse_fixture(:siphon_deployments, rows)
  end

  def full_paths_argument(*records)
    "[#{records.map { |record| "\"#{record.full_path}\"" }.join(', ')}]"
  end

  def field_arguments(filters = nil)
    args = [scope_arguments, filters].compact_blank.join("\n")

    args.blank? ? '' : "(#{args})"
  end

  shared_examples 'reports inaccessible sources' do
    it 'reports the requested sources as inaccessible for guest' do
      post_graphql(access_query, current_user: guest)

      expect(graphql_errors).to match(
        [hash_including('message' => "The following sources are not accessible: #{inaccessible_source.full_path}")]
      )
    end

    it 'reports the requested sources as inaccessible when dora4_analytics is not licensed' do
      stub_licensed_features(dora4_analytics: false)

      post_graphql(access_query, current_user: current_user)

      expect(graphql_errors).to match(
        [hash_including('message' => "The following sources are not accessible: #{inaccessible_source.full_path}")]
      )
    end
  end

  shared_examples 'deployments query' do
    context 'when querying with filters and dimensions' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                deployments#{field_arguments(%(
                  ref: ["main"]
                  finishedAtFrom: "#{30.days.ago.iso8601}"
                  finishedAtTo: "#{5.days.ago.iso8601}"
                ))} {
                  aggregated(
                    orderBy: [
                      { identifier: "status", direction: ASC }
                    ]
                  ) {
                    nodes {
                      dimensions {
                        status
                        ref
                      }
                      totalCount
                      successRate
                      failureRate
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns filtered and aggregated deployment data', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes')

        expect(nodes.size).to eq(2)

        expect(nodes[0]).to eq(
          'dimensions' => {
            'status' => 'success',
            'ref' => 'main'
          },
          'totalCount' => 2,
          'successRate' => 1.0,
          'failureRate' => 0.0
        )

        expect(nodes[1]).to eq(
          'dimensions' => {
            'status' => 'failed',
            'ref' => 'main'
          },
          'totalCount' => 1,
          'successRate' => 0.0,
          'failureRate' => 1.0
        )
      end
    end

    context 'when querying without filters' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                deployments#{field_arguments} {
                  aggregated {
                    nodes {
                      totalCount
                      successRate
                      failureRate
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'aggregates all deployments in scope' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes')

        expect(nodes.size).to eq(1)
        expect(nodes[0]).to match(
          'totalCount' => expected_total_count,
          'successRate' => be_within(0.01).of(expected_success_rate),
          'failureRate' => be_within(0.01).of(expected_failure_rate)
        )
      end
    end

    context 'when querying the duration measurement group' do
      let(:deployments_data) do
        [
          { id: 1, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
            created_at: 10.days.ago, finished_at: 10.days.ago + 100.seconds, project: project1 },
          { id: 2, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
            created_at: 10.days.ago, finished_at: 10.days.ago + 200.seconds, project: project1 },
          { id: 3, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
            created_at: 10.days.ago, finished_at: 10.days.ago + 300.seconds, project: project1 }
        ]
      end

      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                deployments#{field_arguments} {
                  aggregated {
                    nodes {
                      duration {
                        min
                        max
                        mean
                        quantile(quantile: 0.5)
                        sum
                      }
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns nested duration aggregates' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes')

        expect(nodes.size).to eq(1)
        expect(nodes[0]).to eq(
          'duration' => {
            'min' => 100,
            'max' => 300,
            'mean' => 200.0,
            'quantile' => 200.0,
            'sum' => 600
          }
        )
      end
    end

    context 'when querying count' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                deployments#{field_arguments(%(ref: ["main", "develop"]))} {
                  aggregated {
                    count
                    nodes {
                      dimensions {
                        ref
                      }
                      totalCount
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns the number of aggregated rows independently of pagination' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        data = graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated')
        expect(data['count']).to eq(expected_ref_count)
      end
    end

    context 'when filtering by user Global ID and grouping by user' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                deployments#{field_arguments(%(userId: ["#{user1.to_global_id}"]))} {
                  aggregated {
                    nodes {
                      dimensions {
                        user { id }
                      }
                      totalCount
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns deployments created by the given user with the resolved association' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes')

        expect(nodes).to eq([{
          'dimensions' => { 'user' => { 'id' => user1.to_global_id.to_s } },
          'totalCount' => expected_user1_count
        }])
      end
    end

    context 'when filtering by environment Global ID and grouping by environment' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                deployments#{field_arguments(%(environmentId: ["#{environment1.to_global_id}"]))} {
                  aggregated {
                    nodes {
                      dimensions {
                        environment { id }
                      }
                      totalCount
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns deployments scoped to the given environment with the resolved association' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes')

        expect(nodes).to eq([{
          'dimensions' => { 'environment' => { 'id' => environment1.to_global_id.to_s } },
          'totalCount' => expected_environment1_count
        }])
      end
    end
  end

  context 'for group' do
    let(:query_type) { 'group' }
    let(:resource_query) { %(group(fullPath: "#{group.full_path}")) }
    let(:scope_arguments) { '' }
    let(:inaccessible_source) { group }
    # project1 has 6 deployments in the group scope (project2 is outside the group)
    let(:expected_total_count) { 6 }
    let(:expected_success_rate) { 4.0 / 6.0 }
    let(:expected_failure_rate) { 1.0 / 6.0 }
    let(:expected_ref_count) { 2 } # main and develop
    let(:expected_environment1_count) { 5 } # project1 deployments in environment1
    let(:expected_user1_count) { 3 } # rows 1-3; row 7 is user1 in project2, outside every scope

    it_behaves_like 'deployments query'
    it_behaves_like 'reports inaccessible sources'
    it_behaves_like 'a Siphon-dependent aggregation engine' do
      let(:siphon_query) { access_query }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_dora_metric, :read_group] do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_dora_metric, :read_group] do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:skipped_data_path) { %i[group analytics deployments aggregated nodes] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:parent_data_path) { %i[group analytics] }
      let(:field_data_path) { %i[group analytics deployments] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end
  end

  context 'for project' do
    let(:query_type) { 'project' }
    let(:resource_query) { %(project(fullPath: "#{project1.full_path}")) }
    let(:scope_arguments) { '' }
    let(:inaccessible_source) { project1 }
    # project1 has 6 deployments
    let(:expected_total_count) { 6 }
    let(:expected_success_rate) { 4.0 / 6.0 }
    let(:expected_failure_rate) { 1.0 / 6.0 }
    let(:expected_ref_count) { 2 } # main and develop
    let(:expected_environment1_count) { 5 } # project1 deployments in environment1
    let(:expected_user1_count) { 3 } # rows 1-3; row 7 is user1 in project2, outside every scope

    it_behaves_like 'deployments query'
    it_behaves_like 'reports inaccessible sources'

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_dora_metric, :read_project] do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_dora_metric, :read_project] do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:skipped_data_path) { %i[project analytics deployments aggregated nodes] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:parent_data_path) { %i[project analytics] }
      let(:field_data_path) { %i[project analytics deployments] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end
  end

  context 'for organization' do
    let(:query_type) { 'organization' }
    let(:resource_query) { %(organization(id: "#{organization.to_global_id}")) }
    let(:scope_arguments) { %(descendantsScope: { groupFullPaths: #{full_paths_argument(group)} }) }
    let(:inaccessible_source) { group }
    # group has 6 deployments (project2 belongs to group2)
    let(:expected_total_count) { 6 }
    let(:expected_success_rate) { 4.0 / 6.0 }
    let(:expected_failure_rate) { 1.0 / 6.0 }
    let(:expected_ref_count) { 2 } # main and develop
    let(:expected_environment1_count) { 5 } # project1 deployments in environment1
    let(:expected_user1_count) { 3 } # rows 1-3; row 7 is user1 in project2, outside every scope

    it_behaves_like 'deployments query'
    it_behaves_like 'reports inaccessible sources'

    context 'when requesting multiple groups' do
      let(:scope_arguments) { %(descendantsScope: { groupFullPaths: #{full_paths_argument(group, group2)} }) }

      it 'aggregates data across the requested groups' do
        post_graphql(access_query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes'))
          .to eq([{ 'totalCount' => 7 }])
      end
    end

    context 'when requesting a mix of groups and projects' do
      let(:scope_arguments) do
        <<~ARGS
          descendantsScope: {
            groupFullPaths: #{full_paths_argument(group)}
            projectFullPaths: #{full_paths_argument(project2)}
          }
        ARGS
      end

      it 'aggregates data from both the group and the project' do
        post_graphql(access_query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes'))
          .to eq([{ 'totalCount' => 7 }])
      end
    end

    context 'when no sources are requested' do
      let_it_be(:organization_owner) do
        create(:user).tap { |user| create(:organization_user, :owner, organization: organization, user: user) }
      end

      let(:scope_arguments) { nil }

      it 'aggregates the whole organization for an organization owner' do
        post_graphql(access_query, current_user: organization_owner)

        expect(graphql_errors).to be_nil
        expect(graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes'))
          .to eq([{ 'totalCount' => 7 }])
      end

      it 'aggregates the top-level groups of other users' do
        group_reporter = create(:user, reporter_of: group)

        post_graphql(access_query, current_user: group_reporter)

        expect(graphql_errors).to be_nil
        expect(graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes'))
          .to eq([{ 'totalCount' => 6 }])
      end

      it 'reports no accessible groups to users who cannot read the analytics' do
        post_graphql(access_query, current_user: guest)

        expect_graphql_errors_to_include(/No top-level groups with accessible analytics found/)
      end

      context 'when on GitLab.com', :saas do
        it 'aggregates the top-level groups of the user' do
          post_graphql(access_query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(graphql_data.dig(query_type, 'analytics', 'deployments', 'aggregated', 'nodes'))
            .to eq([{ 'totalCount' => 7 }])
        end

        it 'does not aggregate the whole organization for an organization owner' do
          post_graphql(access_query, current_user: organization_owner)

          expect_graphql_errors_to_include(/No top-level groups with accessible analytics found/)
        end
      end
    end
  end

  describe 'user dimension' do
    let(:deployments_data) do
      [
        { id: 1, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
          user_id: user1.id, created_at: 10.days.ago, finished_at: 10.days.ago, project: project1 },
        { id: 2, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
          user_id: user2.id, created_at: 10.days.ago, finished_at: 10.days.ago, project: project1 },
        { id: 3, ref: 'main', status: ::Deployment.statuses[:success], environment_id: environment1.id,
          user_id: nil, created_at: 10.days.ago, finished_at: 10.days.ago, project: project1 }
      ]
    end

    let(:query) do
      <<~QUERY
        query {
          group(fullPath: "#{group.full_path}") {
            analytics {
              deployments {
                aggregated {
                  nodes {
                    dimensions {
                      user {
                        id
                      }
                    }
                    totalCount
                  }
                }
              }
            }
          }
        }
      QUERY
    end

    it 'resolves the user association and returns null when a deployment has no user', :aggregate_failures do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil

      nodes = graphql_data.dig('group', 'analytics', 'deployments', 'aggregated', 'nodes')

      expect(nodes).to match_array([
        { 'dimensions' => { 'user' => { 'id' => user1.to_global_id.to_s } }, 'totalCount' => 1 },
        { 'dimensions' => { 'user' => { 'id' => user2.to_global_id.to_s } }, 'totalCount' => 1 },
        { 'dimensions' => { 'user' => nil }, 'totalCount' => 1 }
      ])
    end
  end

  describe 'negative filters' do
    def negative_filter_query(filters)
      <<~QUERY
        query {
          group(fullPath: "#{group.full_path}") {
            analytics {
              deployments(#{filters}) {
                aggregated {
                  nodes { totalCount }
                }
              }
            }
          }
        }
      QUERY
    end

    it 'excludes the given statuses' do
      post_graphql(negative_filter_query('statusNot: ["success"]'), current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('group', 'analytics', 'deployments', 'aggregated', 'nodes'))
        .to eq([{ 'totalCount' => 2 }])
    end

    it 'excludes the given user, along with deployments that have no user' do
      post_graphql(
        negative_filter_query(%(userIdNot: ["#{user1.to_global_id}"])),
        current_user: current_user
      )

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('group', 'analytics', 'deployments', 'aggregated', 'nodes'))
        .to eq([{ 'totalCount' => 2 }])
    end
  end
end
