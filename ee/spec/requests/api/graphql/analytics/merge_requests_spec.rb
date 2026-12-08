# frozen_string_literal: true

require 'spec_helper'

RSpec.describe '(Group|Project|Organization).analytics.mergeRequests', :click_house, time_travel_to: '2026-01-30',
  feature_category: :value_stream_management do
  include GraphqlHelpers
  include ClickHouseHelpers

  let_it_be(:organization) { create(:organization, :public) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:group2) { create(:group, organization: organization) }
  let_it_be(:project1) { create(:project, group: group) }
  let_it_be(:project2) { create(:project, group: group2) }
  let_it_be(:current_user) { create(:user, organization: organization, reporter_of: [group, group2]) }
  let_it_be(:guest) { create(:user, guest_of: [group, group2]) }
  let_it_be(:user1) { create(:user) }
  let_it_be(:user2) { create(:user) }

  let(:state) { MergeRequest.available_states }

  let(:merge_requests_data) do
    [
      { id: 1, target_branch: 'main', state_id: state[:merged], author_id: user1.id, created_at: 100.days.ago,
        metric_merged_at: 100.days.ago + 100.seconds, project: project1 },
      { id: 2, target_branch: 'main', state_id: state[:merged], author_id: user1.id, created_at: 50.days.ago,
        metric_merged_at: 50.days.ago + 200.seconds, project: project1 },
      # ids 3-6 were created by Duo Agent Platform sessions
      { id: 3, target_branch: 'main', state_id: state[:closed], author_id: user1.id, created_at: 15.days.ago,
        project: project1, created_by_duo: true },
      { id: 4, target_branch: 'main', state_id: state[:merged], author_id: user2.id, created_at: 12.days.ago,
        metric_merged_at: 12.days.ago + 300.seconds, project: project1, created_by_duo: true },
      { id: 5, target_branch: 'develop', state_id: state[:opened], author_id: user2.id, created_at: 8.days.ago,
        project: project1, created_by_duo: true },
      { id: 6, target_branch: 'develop', state_id: state[:merged], author_id: user2.id, created_at: 8.days.ago,
        metric_merged_at: 8.days.ago + 400.seconds, project: project1, created_by_duo: true },
      # group2 scope
      { id: 7, target_branch: 'main', state_id: state[:merged], author_id: user1.id, created_at: 8.days.ago,
        metric_merged_at: 8.days.ago + 500.seconds, project: project2 }
    ]
  end

  let(:access_query) do
    <<~QUERY
      query {
        #{resource_query} {
          analytics {
            mergeRequests#{field_arguments} {
              aggregated {
                nodes { totalCount }
              }
            }
          }
        }
      }
    QUERY
  end

  let(:analytics_query) do
    <<~QUERY
      query {
        #{resource_query} {
          analytics { __typename }
        }
      }
    QUERY
  end

  before do
    stub_feature_flags(aggregation_engine_request_limits: false)
    stub_licensed_features(license_feature_key => true)
    allow(Gitlab::ClickHouse).to receive_messages(globally_enabled_for_analytics?: true, siphon_enabled?: true)

    insert_merge_requests_to_click_house(merge_requests_data)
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
        [hash_including('message' => "The following sources are not accessible: #{group.full_path}")]
      )
    end

    it 'reports the requested sources as inaccessible when cycle_analytics_for_groups is not licensed' do
      stub_licensed_features(license_feature_key => false)

      post_graphql(access_query, current_user: current_user)

      expect(graphql_errors).to match(
        [hash_including('message' => "The following sources are not accessible: #{group.full_path}")]
      )
    end
  end

  shared_examples 'mergeRequests query' do
    context 'when querying with filters and dimensions' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(%(
                  targetBranch: ["main"]
                  createdAtFrom: "#{30.days.ago.iso8601}"
                  createdAtTo: "#{5.days.ago.iso8601}"
                ))} {
                  aggregated(
                    orderBy: [{ identifier: "stateId", direction: ASC }]
                  ) {
                    nodes {
                      dimensions {
                        targetBranch
                        stateId
                      }
                      totalCount
                      throughputCount
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns filtered and aggregated merge request data', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')

        expect(nodes).to eq([
          {
            'dimensions' => { 'targetBranch' => 'main', 'stateId' => 'closed' },
            'totalCount' => 1,
            'throughputCount' => 0
          },
          {
            'dimensions' => { 'targetBranch' => 'main', 'stateId' => 'merged' },
            'totalCount' => 1,
            'throughputCount' => 1
          }
        ])
      end
    end

    context 'when querying without filters' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments} {
                  aggregated {
                    nodes {
                      totalCount
                      throughputCount
                      timeToMergeQuantile(quantile: 0.5)
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'aggregates all merge requests in scope' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')

        expect(nodes.size).to eq(1)
        expect(nodes[0]).to match(
          'totalCount' => expected_total_count,
          'throughputCount' => expected_throughput_count,
          'timeToMergeQuantile' => be_within(50_000).of(250_000.0)
        )
      end
    end

    context 'when querying the timeToMerge measurement group' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments} {
                  aggregated {
                    nodes {
                      timeToMerge {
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

      it 'returns nested time to merge aggregates' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')

        expect(nodes.size).to eq(1)
        expect(nodes[0]).to eq(
          'timeToMerge' => {
            'min' => 100,
            'max' => 400,
            'mean' => 250.0,
            'quantile' => 250.0,
            'sum' => 1000
          }
        )
      end
    end

    context 'when filtering by author Global ID and grouping by author' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(%(authorId: ["#{user1.to_global_id}"]))} {
                  aggregated {
                    nodes {
                      dimensions {
                        author { id }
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

      it 'returns merge requests opened by the given author with the resolved association' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')

        expect(nodes).to eq([{
          'dimensions' => { 'author' => { 'id' => user1.to_global_id.to_s } },
          'totalCount' => 3
        }])
      end
    end

    context 'when grouping by project and top-level group' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments} {
                  aggregated {
                    nodes {
                      dimensions {
                        project { id fullPath }
                        group(depth: 1) { id fullPath }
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

      it 'returns merge requests grouped by their resolved project and group' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')

        expect(nodes).to eq([{
          'dimensions' => {
            'project' => { 'id' => project1.to_global_id.to_s, 'fullPath' => project1.full_path },
            'group' => { 'id' => group.to_global_id.to_s, 'fullPath' => group.full_path }
          },
          'totalCount' => expected_total_count
        }])
      end
    end

    context 'when querying count' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(%(targetBranch: ["main", "develop"]))} {
                  aggregated {
                    count
                    nodes {
                      dimensions {
                        targetBranch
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

        data = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated')
        expect(data['count']).to eq(expected_branch_count)
      end
    end

    context 'when grouping by createdByDuo and requesting acceptanceRate' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments} {
                  aggregated(
                    orderBy: [{ identifier: "createdByDuo", direction: ASC }]
                  ) {
                    nodes {
                      dimensions {
                        createdByDuo
                      }
                      totalCount
                      acceptanceRate
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns the acceptance rate for Duo-created and other merge requests' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')

        # non-Duo: ids 1, 2 (both merged); Duo: ids 3-6 (4 and 6 merged)
        expect(nodes).to eq([
          { 'dimensions' => { 'createdByDuo' => false }, 'totalCount' => 2, 'acceptanceRate' => 1.0 },
          { 'dimensions' => { 'createdByDuo' => true }, 'totalCount' => 4, 'acceptanceRate' => 0.5 }
        ])
      end
    end

    context 'when filtering by createdByDuo' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(%(createdByDuo: [true]))} {
                  aggregated {
                    nodes {
                      totalCount
                      throughputCount
                      acceptanceRate
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns only merge requests created by Duo' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')
        expect(nodes).to eq([{ 'totalCount' => 4, 'throughputCount' => 2, 'acceptanceRate' => 0.5 }])
      end
    end

    context 'when filtering by authorHuman' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(filters)} {
                  aggregated {
                    nodes {
                      totalCount
                      throughputCount
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      # user2 authors ids 4-6, all created by Duo, and is a bot in ClickHouse.
      before do
        user_types = HasUserType::USER_TYPES
        clickhouse_fixture(:siphon_users, [
          { id: user1.id, user_type: user_types[:human] },
          { id: user2.id, user_type: user_types[:project_bot] }
        ])
        reload_non_human_users_dict
      end

      # A loaded dictionary returns rows, so the suite's truncate hook would try to TRUNCATE it and fail.
      after do
        ClickHouse::Client.execute('TRUNCATE TABLE siphon_users', :main)
        reload_non_human_users_dict
      end

      def reload_non_human_users_dict
        ClickHouse::Client.execute('SYSTEM RELOAD DICTIONARY non_human_users_dict', click_house_admin_database)
      end

      context 'with authorHuman: [false]' do
        let(:filters) { 'authorHuman: [false]' }

        it 'returns only merge requests by non-human authors' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil

          nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')
          expect(nodes).to match_array([{ 'totalCount' => 3, 'throughputCount' => 2 }])
        end
      end

      context 'with authorHuman: [true] and createdByDuo: [true]' do
        let(:filters) { 'authorHuman: [true], createdByDuo: [true]' }

        it 'returns only Duo-created merge requests by human authors' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil

          nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')
          expect(nodes).to match_array([{ 'totalCount' => 1, 'throughputCount' => 0 }])
        end
      end
    end

    context 'when filtering by state name and merge time range' do
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(%(
                  stateId: ["merged"]
                  metricMergedAtFrom: "#{20.days.ago.iso8601}"
                  metricMergedAtTo: "#{5.days.ago.iso8601}"
                ))} {
                  aggregated {
                    nodes { totalCount }
                  }
                }
              }
            }
          }
        QUERY
      end

      it 'returns merge requests matching the state and merge time filters' do
        post_graphql(query, current_user: current_user)

        expect(graphql_errors).to be_nil

        nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')
        expect(nodes).to eq([{ 'totalCount' => expected_merged_in_range_count }])
      end
    end
  end

  context 'for group' do
    let(:query_type) { 'group' }
    let(:resource_query) { %(group(fullPath: "#{group.full_path}")) }
    let(:scope_arguments) { '' }
    let(:license_feature_key) { :cycle_analytics_for_groups }
    # project1 has 6 merge requests in the group scope (project2 is outside the group)
    let(:expected_total_count) { 6 }
    let(:expected_throughput_count) { 4 }
    let(:expected_branch_count) { 2 } # main and develop
    let(:expected_merged_in_range_count) { 2 } # ids 4 and 6

    it_behaves_like 'mergeRequests query'
    it_behaves_like 'reports inaccessible sources'
    it_behaves_like 'a Siphon-dependent aggregation engine' do
      let(:siphon_query) { access_query }
    end

    context 'when request limits are enabled' do
      let(:filters) { nil }
      let(:selection) { 'totalCount' }
      let(:query) do
        <<~QUERY
          query {
            #{resource_query} {
              analytics {
                mergeRequests#{field_arguments(filters)} {
                  aggregated {
                    nodes { #{selection} }
                  }
                }
              }
            }
          }
        QUERY
      end

      before do
        stub_feature_flags(aggregation_engine_request_limits: true)
      end

      shared_examples 'rejects the query' do |message|
        it 'rejects the query' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to match([hash_including('message' => message)])
        end
      end

      shared_examples 'returns the aggregated data' do
        it 'returns the aggregated data' do
          post_graphql(query, current_user: current_user)

          expect(graphql_errors).to be_nil
          expect(graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')).to be_present
        end
      end

      context 'without a date range' do
        it_behaves_like 'rejects the query', 'a date range start is required: set createdAtFrom or metricMergedAtFrom'
      end

      context 'with only the end of a date range' do
        let(:filters) { %(createdAtTo: "#{5.days.ago.iso8601}") }

        it_behaves_like 'rejects the query', 'a date range start is required: set createdAtFrom or metricMergedAtFrom'
      end

      context 'with only the start of a date range' do
        let(:filters) { %(createdAtFrom: "#{30.days.ago.iso8601}") }

        it_behaves_like 'returns the aggregated data'
      end

      context 'with a date range spanning the maximum' do
        let(:filters) { %(createdAtFrom: "#{366.days.ago.iso8601}" createdAtTo: "#{Time.current.iso8601}") }

        it_behaves_like 'returns the aggregated data'
      end

      context 'with a date range spanning more than the maximum' do
        let(:filters) { %(createdAtFrom: "#{367.days.ago.iso8601}" createdAtTo: "#{Time.current.iso8601}") }

        it_behaves_like 'rejects the query', 'the createdAt date range may not span more than 366 days'
      end

      context 'with an end-only range next to a bounded range on another filter' do
        let(:filters) do
          %(createdAtTo: "#{Time.current.iso8601}"
            metricMergedAtFrom: "#{30.days.ago.iso8601}" metricMergedAtTo: "#{Time.current.iso8601}")
        end

        it_behaves_like 'returns the aggregated data'
      end

      context 'with more dimensions than the maximum through aliases' do
        let(:filters) { %(createdAtFrom: "#{30.days.ago.iso8601}") }
        let(:selection) { "dimensions { #{Array.new(11) { |i| "branch#{i}: targetBranch" }.join(' ')} } totalCount" }

        it_behaves_like 'rejects the query', 'too many dimensions requested: 11 of a maximum of 10'
      end

      context 'with more metrics than the maximum through aliases' do
        let(:filters) { %(createdAtFrom: "#{30.days.ago.iso8601}") }
        let(:selection) { Array.new(21) { |i| "count#{i}: totalCount" }.join(' ') }

        it_behaves_like 'rejects the query', 'too many metrics requested: 21 of a maximum of 20'
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(aggregation_engine_request_limits: false)
        end

        it_behaves_like 'returns the aggregated data'
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_cycle_analytics, :read_group] do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_cycle_analytics, :read_group] do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:skipped_data_path) { %i[group analytics merge_requests aggregated nodes] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    context 'when the group is private' do
      # A private group, so the public-access bypass does not apply and
      # GroupType's read_group directive is the only gate in front of analytics.
      let_it_be(:private_group) { create(:group, :private, organization: organization, reporters: current_user) }

      let(:resource_query) { %(group(fullPath: "#{private_group.full_path}")) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type', :read_group do
        let(:user) { current_user }
        let(:boundary_object) { private_group }
        let(:skipped_data_path) { %i[group analytics] }
        let(:request) { post_graphql(analytics_query, token: { personal_access_token: pat }) }
      end
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:parent_data_path) { %i[group analytics] }
      let(:field_data_path) { %i[group analytics merge_requests] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end
  end

  context 'for project' do
    let(:query_type) { 'project' }
    let(:resource_query) { %(project(fullPath: "#{project1.full_path}")) }
    let(:scope_arguments) { '' }
    let(:license_feature_key) { :cycle_analytics_for_projects }
    # project1 has 6 merge requests
    let(:expected_total_count) { 6 }
    let(:expected_throughput_count) { 4 }
    let(:expected_branch_count) { 2 } # main and develop
    let(:expected_merged_in_range_count) { 2 } # ids 4 and 6

    it_behaves_like 'mergeRequests query'

    it 'returns data for guest (value stream analytics for a single project is unrestricted)' do
      post_graphql(access_query, current_user: guest)

      nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')
      expect(nodes).to eq([{ 'totalCount' => expected_total_count }])
    end

    it 'returns data even when cycle_analytics_for_projects is not licensed' do
      stub_licensed_features(license_feature_key => false)

      post_graphql(access_query, current_user: current_user)

      nodes = graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')
      expect(nodes).to eq([{ 'totalCount' => expected_total_count }])
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_cycle_analytics, :read_project] do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_cycle_analytics, :read_project] do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:skipped_data_path) { %i[project analytics merge_requests aggregated nodes] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type', :read_project do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:skipped_data_path) { %i[project analytics] }
      let(:request) { post_graphql(analytics_query, token: { personal_access_token: pat }) }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:user) { current_user }
      let(:boundary_object) { project1 }
      let(:parent_data_path) { %i[project analytics] }
      let(:field_data_path) { %i[project analytics merge_requests] }
      let(:request) { post_graphql(access_query, token: { personal_access_token: pat }) }
    end
  end

  context 'when request limits are enabled for a top-level group only' do
    let_it_be(:subgroup) { create(:group, parent: group, organization: organization) }

    let(:license_feature_key) { :cycle_analytics_for_groups }
    let(:organization_scope) { %((descendantsScope: { groupFullPaths: #{full_paths_argument(group)} })) }

    before do
      stub_licensed_features(cycle_analytics_for_groups: true, cycle_analytics_for_projects: true)
      stub_feature_flags(aggregation_engine_request_limits: group)
    end

    def limits_query(resource_query, arguments = '')
      <<~QUERY
        query {
          #{resource_query} {
            analytics {
              mergeRequests#{arguments} {
                aggregated { nodes { totalCount } }
              }
            }
          }
        }
      QUERY
    end

    def expect_limited
      expect(graphql_errors).to match([hash_including('message' => a_string_matching(/date range start is required/))])
    end

    def expect_not_limited(query_type)
      expect(graphql_errors).to be_nil
      expect(graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes')).to be_present
    end

    it 'limits a project under the group' do
      post_graphql(limits_query(%(project(fullPath: "#{project1.full_path}"))), current_user: current_user)

      expect_limited
    end

    it 'limits a subgroup of the group' do
      post_graphql(limits_query(%(group(fullPath: "#{subgroup.full_path}"))), current_user: current_user)

      expect_limited
    end

    it 'does not limit a project under another top-level group' do
      post_graphql(limits_query(%(project(fullPath: "#{project2.full_path}"))), current_user: current_user)

      expect_not_limited('project')
    end

    it 'does not limit the organization entry point' do
      post_graphql(limits_query(%(organization(id: "#{organization.to_global_id}")), organization_scope),
        current_user: current_user)

      expect_not_limited('organization')
    end

    context 'when the flag is enabled for the organization' do
      before do
        stub_feature_flags(aggregation_engine_request_limits: organization)
      end

      it 'limits the organization entry point' do
        post_graphql(limits_query(%(organization(id: "#{organization.to_global_id}")), organization_scope),
          current_user: current_user)

        expect_limited
      end
    end
  end

  context 'for organization' do
    let(:query_type) { 'organization' }
    let(:resource_query) { %(organization(id: "#{organization.to_global_id}")) }
    let(:scope_arguments) { %(descendantsScope: { groupFullPaths: #{full_paths_argument(group)} }) }
    let(:license_feature_key) { :cycle_analytics_for_groups }
    # group has 6 merge requests (project2 belongs to group2)
    let(:expected_total_count) { 6 }
    let(:expected_throughput_count) { 4 }
    let(:expected_branch_count) { 2 } # main and develop
    let(:expected_merged_in_range_count) { 2 } # ids 4 and 6

    it_behaves_like 'mergeRequests query'
    it_behaves_like 'reports inaccessible sources'

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_organization do
      let(:user) { current_user }
      let(:boundary_object) { :instance }
      let(:skipped_data_path) { %i[organization analytics] }
      let(:request) { post_graphql(analytics_query, token: { personal_access_token: pat }) }
    end

    context 'when requesting multiple groups' do
      let(:scope_arguments) { %(descendantsScope: { groupFullPaths: #{full_paths_argument(group, group2)} }) }

      it 'aggregates data across the requested groups' do
        post_graphql(access_query, current_user: current_user)

        expect(graphql_errors).to be_nil
        expect(graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes'))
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
        expect(graphql_data.dig(query_type, 'analytics', 'mergeRequests', 'aggregated', 'nodes'))
          .to eq([{ 'totalCount' => 7 }])
      end
    end
  end

  describe 'negative filters' do
    using RSpec::Parameterized::TableSyntax

    let(:license_feature_key) { :cycle_analytics_for_groups }

    def negative_filter_query(filters)
      <<~QUERY
        query {
          group(fullPath: "#{group.full_path}") {
            analytics {
              mergeRequests(#{filters}) {
                aggregated {
                  nodes { totalCount }
                }
              }
            }
          }
        }
      QUERY
    end

    it 'excludes the given target branch' do
      post_graphql(negative_filter_query('targetBranchNot: ["main"]'), current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('group', 'analytics', 'mergeRequests', 'aggregated', 'nodes'))
        .to eq([{ 'totalCount' => 2 }])
    end

    it 'excludes the given author' do
      post_graphql(
        negative_filter_query(%(authorIdNot: ["#{user1.to_global_id}"])),
        current_user: current_user
      )

      expect(graphql_errors).to be_nil
      expect(graphql_data.dig('group', 'analytics', 'mergeRequests', 'aggregated', 'nodes'))
        .to eq([{ 'totalCount' => 3 }])
    end

    where(:filter, :identifier) do
      'stateId'    | 'state_id'
      'stateIdNot' | 'state_id_not'
    end

    with_them do
      it 'returns an error for an unrecognized state' do
        post_graphql(negative_filter_query(%(#{filter}: ["merged", "typo"])), current_user: current_user)

        expect(graphql_errors).to match(
          [hash_including('message' => a_string_including("Invalid values for filter `#{identifier}`: typo"))]
        )
      end
    end
  end
end
