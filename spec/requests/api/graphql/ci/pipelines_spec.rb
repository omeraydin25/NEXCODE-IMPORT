# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project(fullPath).pipelines', feature_category: :continuous_integration do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :repository, :public) }
  let_it_be(:user) { create(:user) }
  let_it_be(:user_token) { create(:personal_access_token, user: user) }
  let_it_be(:private_project) { create(:project, :private) }
  let_it_be(:other_public_project) { create(:project, :public) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }

  let(:shared_tokens) { [user_token] }

  around do |example|
    travel_to(Time.current) { example.run }
  end

  def api(path, current_user = nil, **kwargs)
    token = shared_tokens.find { |shared_token| shared_token.user_id == current_user&.id }
    return super if token.nil? || kwargs.except(:version).any?

    super(path, nil, **kwargs, personal_access_token: token)
  end

  describe 'name filter' do
    let_it_be(:named_pipeline) do
      create(:ci_pipeline, :success, project: project, user: user, name: 'Nightly build', ref: 'feature', source: 'web')
    end

    let_it_be(:failed_pipeline) do
      create(:ci_pipeline, :failed, project: project, user: user, name: 'Nightly build', ref: 'feature', source: 'web')
    end

    let_it_be(:other_pipeline) { create(:ci_pipeline, :success, project: project, name: 'Other build') }
    let_it_be(:unnamed_pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:other_project_pipeline) do
      create(:ci_pipeline, project: other_public_project, name: 'Nightly build')
    end

    let(:name) { 'Nightly build' }
    let(:variables) { { fullPath: project.full_path, name: name } }
    let(:query) do
      <<~GRAPHQL
        query(
          $fullPath: ID!
          $name: String
          $status: PipelineStatusEnum
          $ref: String
          $source: String
          $username: String
          $scope: PipelineScopeEnum
          $first: Int
          $last: Int
          $after: String
          $before: String
          $countLimit: Int = 1000
        ) {
          project(fullPath: $fullPath) {
            pipelines(
              name: $name
              status: $status
              ref: $ref
              source: $source
              username: $username
              scope: $scope
              first: $first
              last: $last
              after: $after
              before: $before
            ) {
              nodes { id }
              count(limit: $countLimit)
              pageInfo {
                startCursor
                endCursor
                hasPreviousPage
                hasNextPage
              }
            }
          }
        }
      GRAPHQL
    end

    it 'returns only pipelines with the exact name in the project' do
      post_graphql(query, current_user: user, variables: variables)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
        a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline)
      )
      expect(graphql_data_at(:project, :pipelines, :count)).to eq(2)
    end

    it 'paginates matching pipelines without changing their total count' do
      post_graphql(query, current_user: user, variables: variables.merge(first: 1))

      expect(graphql_errors).to be_nil
      first_page = graphql_data_at(:project, :pipelines)
      expect(first_page['nodes'].size).to eq(1)
      expect(first_page['count']).to eq(2)
      expect(first_page.dig('pageInfo', 'hasNextPage')).to be true
      expect(first_page.dig('pageInfo', 'endCursor')).to be_present

      post_graphql(query, current_user: user,
        variables: variables.merge(first: 1, after: first_page.dig('pageInfo', 'endCursor')))

      expect(graphql_errors).to be_nil
      second_page = graphql_data_at(:project, :pipelines)
      expect(second_page['count']).to eq(2)
      expect(second_page.dig('pageInfo', 'hasNextPage')).to be false
      expect(first_page['nodes'] + second_page['nodes']).to contain_exactly(
        a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline)
      )
    end

    it 'combines the name with the status filter and count' do
      post_graphql(query, current_user: user, variables: variables.merge(status: 'SUCCESS'))

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(a_graphql_entity_for(named_pipeline))
      expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
    end

    context 'when requesting a count without a supported limit' do
      where(:count_selection) { ['count', 'count(limit: null)', 'count(limit: 1001)'] }

      let(:query) do
        graphql_query_for(:project, { full_path: project.full_path },
          "pipelines(name: \"Nightly build\") { #{count_selection} }")
      end

      with_them do
        it 'rejects the count-only query' do
          post_graphql(query, current_user: user)

          expect_graphql_errors_to_include('Name-filtered pipeline counts require a limit between 1 and 1000.')
          expect(graphql_data_at(:project, :pipelines)).to be_nil
        end
      end
    end

    context 'when a count limit variable is null or exceeds the maximum' do
      where(:count_limit) { [nil, 1001] }

      with_them do
        it 'rejects the query' do
          post_graphql(query, current_user: user, variables: variables.merge(countLimit: count_limit))

          expect_graphql_errors_to_include('Name-filtered pipeline counts require a limit between 1 and 1000.')
          expect(graphql_data_at(:project, :pipelines)).to be_nil
        end
      end
    end

    it 'rejects an unbounded alias alongside a bounded count' do
      query = graphql_query_for(:project, { full_path: project.full_path },
        'pipelines(name: "Nightly build") { boundedCount: count(limit: 1000) exactCount: count }')

      post_graphql(query, current_user: user)

      expect_graphql_errors_to_include('Name-filtered pipeline counts require a limit between 1 and 1000.')
      expect(graphql_data_at(:project, :pipelines)).to be_nil
    end

    it 'rejects an unbounded count inside a named fragment' do
      query = <<~GRAPHQL
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines(name: "Nightly build") {
              count(limit: 1000)
              ...UnboundedCount
            }
          }
        }
        fragment UnboundedCount on PipelineConnection {
          exactCount: count
        }
      GRAPHQL

      post_graphql(query, current_user: user)

      expect_graphql_errors_to_include('Name-filtered pipeline counts require a limit between 1 and 1000.')
      expect(graphql_data_at(:project, :pipelines)).to be_nil
    end

    it 'truncates the count at limit plus one independently of pagination' do
      create(:ci_pipeline, project: project, name: name)

      post_graphql(query, current_user: user, variables: variables.merge(first: 1, countLimit: 1))

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :pipelines, :nodes).size).to eq(1)
      expect(graphql_data_at(:project, :pipelines, :count)).to eq(2)
      expect(graphql_data_at(:project, :pipelines, :page_info, :has_next_page)).to be true
    end

    context 'when no count is selected' do
      where(:count_selection) { ['', 'count @skip(if: true)', 'count @include(if: false)'] }

      let(:query) do
        graphql_query_for(:project, { full_path: project.full_path },
          "pipelines(name: \"Nightly build\") { nodes { id } #{count_selection} }")
      end

      with_them do
        it 'returns the matching pipelines' do
          post_graphql(query, current_user: user)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
            a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline)
          )
          expect(graphql_data_at(:project, :pipelines)).not_to have_key('count')
        end
      end
    end

    context 'when requesting an unbounded count without a name' do
      where(:name, :flag_enabled) do
        [:omitted, nil, '', '   '].product([true, false])
      end

      let(:variables) { name == :omitted ? { fullPath: project.full_path } : super() }
      let(:query) do
        <<~GRAPHQL
          query($fullPath: ID!, $name: String) {
            project(fullPath: $fullPath) {
              pipelines(name: $name) { count }
            }
          }
        GRAPHQL
      end

      before do
        stub_feature_flags(pipeline_name_filter: false) unless flag_enabled
      end

      with_them do
        it 'preserves the exact count' do
          post_graphql(query, current_user: user, variables: variables)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(4)
        end
      end
    end

    context 'when the pipeline name filter feature flag is disabled' do
      before do
        stub_feature_flags(pipeline_name_filter: false)
      end

      it 'ignores the name and returns named and unnamed pipelines' do
        post_graphql(query, current_user: user, variables: variables)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline),
          a_graphql_entity_for(other_pipeline), a_graphql_entity_for(unnamed_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(4)
      end

      it 'preserves other filters while ignoring the name' do
        post_graphql(query, current_user: user, variables: variables.merge(status: 'SUCCESS'))

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(named_pipeline), a_graphql_entity_for(other_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(2)
      end

      context 'when requesting a count without a name-filter limit' do
        where(:count_selection) { ['count', 'count(limit: 1001)'] }

        let(:query) do
          graphql_query_for(:project, { full_path: project.full_path },
            "pipelines(name: \"Nightly build\") { #{count_selection} }")
        end

        with_them do
          it 'preserves the existing count behavior' do
            post_graphql(query, current_user: user)

            expect(graphql_errors).to be_nil
            expect(graphql_data_at(:project, :pipelines, :count)).to eq(4)
          end
        end
      end

      it 'preserves validation of an explicit null count limit' do
        query = graphql_query_for(:project, { full_path: project.full_path },
          'pipelines(name: "Nightly build") { count(limit: null) }')

        post_graphql(query, current_user: user)

        expect_graphql_errors_to_include("limit can't be null")
      end

      context 'when the name is omitted or blank' do
        where(:name) { [:omitted, nil, '', '   '] }

        let(:variables) { name == :omitted ? { fullPath: project.full_path } : super() }

        with_them do
          it 'returns named and unnamed pipelines without filtering by name' do
            post_graphql(query, current_user: user, variables: variables)

            expect(graphql_errors).to be_nil
            expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
              a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline),
              a_graphql_entity_for(other_pipeline), a_graphql_entity_for(unnamed_pipeline)
            )
            expect(graphql_data_at(:project, :pipelines, :count)).to eq(4)
          end
        end
      end

      context 'when the flag is enabled for a specific project' do
        let_it_be(:disabled_project) { create(:project, :public) }
        let_it_be(:disabled_project_pipeline) do
          create(:ci_pipeline, project: disabled_project, name: 'Other build')
        end

        before do
          stub_feature_flags(pipeline_name_filter: project)
        end

        it 'only applies name filtering for that project' do
          post_graphql(query, current_user: user, variables: variables)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
            a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline)
          )
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(2)

          post_graphql(query, current_user: user, variables: variables.merge(fullPath: disabled_project.full_path))

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
            a_graphql_entity_for(disabled_project_pipeline)
          )
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
        end
      end
    end

    context 'when the name is omitted or blank' do
      where(:name) { [:omitted, nil, '', '   '] }

      let(:variables) { name == :omitted ? { fullPath: project.full_path } : super() }

      with_them do
        it 'returns named and unnamed pipelines without filtering by name' do
          post_graphql(query, current_user: user, variables: variables)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
            a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline),
            a_graphql_entity_for(other_pipeline), a_graphql_entity_for(unnamed_pipeline)
          )
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(4)
        end
      end
    end

    context 'when the name contains special characters' do
      let_it_be(:special_pipeline) do
        create(:ci_pipeline, project: project, name: 'Release + 100%_ "qa"/\\: Юникод')
      end

      let_it_be(:similar_pipeline) do
        create(:ci_pipeline, project: project, name: 'Release + 100percent "qa"/\\: Юникод')
      end

      let(:name) { special_pipeline.name }

      it 'matches the literal name passed through GraphQL variables' do
        post_graphql(query, current_user: user, variables: variables)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(a_graphql_entity_for(special_pipeline))
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end
    end

    context 'when the name is a zero-width no-break space' do
      let_it_be(:unicode_pipeline) { create(:ci_pipeline, project: project, name: "\uFEFF") }
      let(:name) { unicode_pipeline.name }

      it 'matches the literal name instead of treating it as blank' do
        post_graphql(query, current_user: user, variables: variables)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(a_graphql_entity_for(unicode_pipeline))
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end
    end

    context 'when combined with the other filters' do
      let_it_be(:different_ref_pipeline) do
        create(:ci_pipeline, :success, project: project, user: user,
          name: 'Nightly build', ref: 'master', source: 'web')
      end

      let_it_be(:different_source_pipeline) do
        create(:ci_pipeline, :success, project: project, user: user,
          name: 'Nightly build', ref: 'feature', source: 'push')
      end

      let_it_be(:different_user_pipeline) do
        create(:ci_pipeline, :success, project: project, name: 'Nightly build', ref: 'feature', source: 'web')
      end

      it 'applies name, ref, source, username, and status to the list and count' do
        post_graphql(query, current_user: user,
          variables: variables.merge(ref: 'feature', source: 'web', username: user.username, status: 'SUCCESS'))

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(a_graphql_entity_for(named_pipeline))
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end
    end

    context 'when combined with only the username' do
      let_it_be(:different_user_pipeline) { create(:ci_pipeline, project: project, name: 'Nightly build') }
      let_it_be(:different_name_pipeline) { create(:ci_pipeline, project: project, user: user, name: 'Other build') }
      let_it_be(:latest_matching_pipeline) do
        create(:ci_pipeline, project: project, user: user, name: 'Nightly build')
      end

      let(:variables) { super().merge(username: user.username) }

      it 'excludes other names and other users from the list and count' do
        post_graphql(query, current_user: user, variables: variables)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(named_pipeline), a_graphql_entity_for(failed_pipeline),
          a_graphql_entity_for(latest_matching_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(3)
      end

      it 'returns no pipelines for an unknown username' do
        post_graphql(query, current_user: user, variables: variables.merge(username: 'unknown-pipeline-author'))

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
      end

      it 'preserves the filters and count when paginating in both directions' do
        post_graphql(query, current_user: user, variables: variables.merge(first: 1))

        expect(graphql_errors).to be_nil
        first_page = graphql_data_at(:project, :pipelines)
        expect(first_page['nodes']).to contain_exactly(a_graphql_entity_for(latest_matching_pipeline))
        expect(first_page['count']).to eq(3)

        post_graphql(query, current_user: user,
          variables: variables.merge(first: 1, after: first_page.dig('pageInfo', 'endCursor')))

        expect(graphql_errors).to be_nil
        second_page = graphql_data_at(:project, :pipelines)
        expect(second_page['nodes']).to contain_exactly(a_graphql_entity_for(failed_pipeline))
        expect(second_page['count']).to eq(3)
        expect(second_page.dig('pageInfo', 'hasPreviousPage')).to be true

        post_graphql(query, current_user: user,
          variables: variables.merge(last: 1, before: second_page.dig('pageInfo', 'startCursor')))

        expect(graphql_errors).to be_nil
        previous_page = graphql_data_at(:project, :pipelines)
        expect(previous_page['nodes']).to eq(first_page['nodes'])
        expect(previous_page['count']).to eq(3)
      end
    end

    context 'when the scope is branch pipelines' do
      let_it_be(:latest_matching_pipeline) do
        create(:ci_pipeline, project: project, name: 'Nightly build', ref: 'master')
      end

      let_it_be(:latest_other_pipeline) do
        create(:ci_pipeline, project: project, name: 'Other build', ref: 'feature')
      end

      it 'filters the latest pipeline per branch without falling back to an older matching pipeline' do
        post_graphql(query, current_user: user, variables: variables.merge(scope: 'BRANCHES'))

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes))
          .to contain_exactly(a_graphql_entity_for(latest_matching_pipeline))
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end
    end

    context 'when the name is partial, has different case, or does not exist' do
      where(:name) { ['Nightly', 'nightly build', 'Missing pipeline'] }

      with_them do
        it 'returns no pipelines' do
          post_graphql(query, current_user: user, variables: variables)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
        end
      end
    end

    context 'when the project is private' do
      let_it_be(:private_pipeline) { create(:ci_pipeline, project: private_project, name: 'Nightly build') }
      let(:variables) { { fullPath: private_project.full_path, name: name } }

      it 'does not expose pipelines to a user without access' do
        post_graphql(query, current_user: user, variables: variables)

        expect(graphql_data_at(:project)).to be_nil
      end

      it 'returns matching pipelines to a project member' do
        member = create(:user, developer_of: private_project)

        post_graphql(query, current_user: member, variables: variables)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(a_graphql_entity_for(private_pipeline))
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end
    end

    context 'when the project is public but public builds are disabled' do
      let_it_be(:restricted_project) { create(:project, :public, public_builds: false) }
      let_it_be(:restricted_pipeline) { create(:ci_pipeline, project: restricted_project, name: 'Nightly build') }
      let_it_be(:member) { create(:user, developer_of: restricted_project) }
      let(:variables) { { fullPath: restricted_project.full_path, name: name } }

      where(:anonymous) { [false, true] }

      with_them do
        it 'does not expose whether an inaccessible pipeline name exists' do
          post_graphql(query, current_user: anonymous ? nil : user, variables: variables.except(:name))

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)

          post_graphql(query, current_user: anonymous ? nil : user, variables: variables)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)

          post_graphql(query, current_user: anonymous ? nil : user,
            variables: variables.merge(name: 'Missing pipeline'))

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
        end
      end

      context 'when the count is unbounded' do
        where(:name, :anonymous) do
          ['Nightly build', 'Missing pipeline'].product([false, true])
        end

        let(:query) do
          <<~GRAPHQL
            query($fullPath: ID!, $name: String) {
              project(fullPath: $fullPath) {
                pipelines(name: $name) { count }
              }
            }
          GRAPHQL
        end

        with_them do
          it 'returns no count or validation error for an inaccessible name' do
            post_graphql(query, current_user: anonymous ? nil : user, variables: variables)

            expect(graphql_errors).to be_nil
            expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
          end
        end
      end

      it 'returns matching pipelines to a project member with build access' do
        post_graphql(query, current_user: member, variables: variables)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(restricted_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end

      it 'returns matching external pipelines to a project member with build access' do
        external_pipeline = create(:ci_pipeline,
          project: restricted_project, source: 'external', name: 'External build')

        post_graphql(query, current_user: member, variables: variables.merge(name: external_pipeline.name))

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(external_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
      end
    end

    context 'when a public project only uses external CI' do
      let_it_be(:external_project) { create(:project, :public, :builds_disabled) }
      let_it_be(:reporter) { create(:user, reporter_of: external_project) }
      let_it_be(:reporter_token) { create(:personal_access_token, user: reporter) }
      let_it_be(:external_pipeline) do
        create(:ci_pipeline, project: external_project, source: 'external', name: 'External build')
      end

      let(:shared_tokens) { super() + [reporter_token] }

      it 'preserves access without a name and requires build access for name filtering' do
        post_graphql(query, current_user: reporter, variables: { fullPath: external_project.full_path })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(external_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)

        post_graphql(query, current_user: reporter, variables: { fullPath: external_project.full_path, name: '' })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
          a_graphql_entity_for(external_pipeline)
        )
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)

        post_graphql(query, current_user: reporter,
          variables: { fullPath: external_project.full_path, name: external_pipeline.name })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
      end

      context 'when the pipeline name filter feature flag is disabled' do
        where(:name) { ['External build', 'Missing pipeline'] }

        let(:query) do
          <<~GRAPHQL
            query($fullPath: ID!, $name: String) {
              project(fullPath: $fullPath) {
                pipelines(name: $name) {
                  nodes { id }
                  count
                }
              }
            }
          GRAPHQL
        end

        before do
          stub_feature_flags(pipeline_name_filter: false)
        end

        with_them do
          it 'preserves access and unbounded counts without requiring build access' do
            post_graphql(query, current_user: reporter,
              variables: { fullPath: external_project.full_path, name: name })

            expect(graphql_errors).to be_nil
            expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(
              a_graphql_entity_for(external_pipeline)
            )
            expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
          end
        end
      end
    end

    context 'when the project is public but CI/CD is only accessible to project members' do
      let_it_be(:restricted_project) { create(:project, :public, :builds_private) }
      let_it_be(:restricted_pipeline) { create(:ci_pipeline, project: restricted_project, name: 'Nightly build') }
      let(:variables) { { fullPath: restricted_project.full_path, name: name } }

      where(:anonymous) { [false, true] }

      with_them do
        it 'does not expose pipeline records or their count' do
          post_graphql(query, current_user: anonymous ? nil : user, variables: variables)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes)).to be_empty
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
        end
      end
    end
  end

  describe 'granular token authorization', :aggregate_failures do
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:project_creator) { create(:user) }
    let_it_be(:project) { create(:project, :private, group: group, creator: project_creator) }
    let_it_be(:user) { create(:user, developer_of: project) }
    let_it_be(:pipeline) { create(:ci_pipeline, project: project) }

    let(:requested_project) { project }
    let(:fields) { 'nodes { id } count(limit: 1000) pageInfo { endCursor hasNextPage }' }
    let(:query) do
      graphql_query_for(:project, { full_path: requested_project.full_path }, "pipelines { #{fields} }")
    end

    let(:pat) do
      create(:granular_pat, user: user, boundary: Authz::Boundary.for(requested_project), permissions: ['read_project'])
    end

    shared_examples 'a hidden pipeline connection' do
      it 'does not expose pipeline records, counts, or pagination metadata #security' do
        post_graphql(query, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project)).to be_present
        expect(graphql_data_at(:project, :pipelines)).to be_nil
      end
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_pipeline] do
      let(:boundary_object) { project }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    context 'when the token only permits reading the project' do
      context 'when requesting the project pipelines' do
        let_it_be(:pat) do
          create(:granular_pat, user: user, boundary: Authz::Boundary.for(project), permissions: ['read_project'])
        end

        where(:fields) do
          [
            'nodes { id } count(limit: 1000) pageInfo { endCursor hasNextPage }',
            'count(limit: 1000)',
            'pageInfo { endCursor hasNextPage }'
          ]
        end

        with_them do
          it_behaves_like 'a hidden pipeline connection'
        end
      end

      context 'when the project has no pipelines' do
        let_it_be(:empty_project) do
          create(:project, :private, group: group, creator: project_creator, developers: [user])
        end

        let(:requested_project) { empty_project }

        it_behaves_like 'a hidden pipeline connection'
      end

      context 'when the project is public' do
        let_it_be(:public_group) { create(:group, :public) }
        let_it_be(:public_project) do
          create(:project, :public, group: public_group, creator: project_creator, developers: [user])
        end

        let_it_be(:public_pipeline) { create(:ci_pipeline, project: public_project) }
        let(:requested_project) { public_project }

        it 'preserves access to publicly readable pipelines' do
          post_graphql(query, token: { personal_access_token: pat })

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:project, :pipelines, :nodes))
            .to contain_exactly(a_graphql_entity_for(public_pipeline))
          expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
          expect(graphql_data_at(:project, :pipelines, :page_info, :end_cursor)).to be_present
          expect(graphql_data_at(:project, :pipelines, :page_info, :has_next_page)).to be false
        end

        context 'when CI/CD is only accessible to project members' do
          let_it_be(:restricted_project) do
            create(:project, :public, :builds_private, group: public_group, creator: project_creator,
              developers: [user])
          end

          let_it_be(:restricted_pipeline) { create(:ci_pipeline, project: restricted_project) }
          let(:requested_project) { restricted_project }

          it_behaves_like 'a hidden pipeline connection'
        end
      end
    end

    context 'when the token permits reading pipelines in another project' do
      let_it_be(:other_project) { create(:project, :private, developers: [user]) }

      let_it_be(:pat) do
        create(:granular_pat, user: user, boundary: Authz::Boundary.for(project), permissions: ['read_project'],
          additional_scopes: [{ boundary: Authz::Boundary.for(other_project), permissions: ['read_pipeline'] }])
      end

      where(:fields) do
        [
          'nodes { id } count(limit: 1000) pageInfo { endCursor hasNextPage }',
          'count(limit: 1000)',
          'pageInfo { endCursor hasNextPage }'
        ]
      end

      with_them do
        it_behaves_like 'a hidden pipeline connection'
      end
    end

    shared_examples 'a visible pipeline connection' do
      it 'returns pipeline records, count, and pagination metadata' do
        post_graphql(query, token: { personal_access_token: pat })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipelines, :nodes)).to contain_exactly(a_graphql_entity_for(pipeline))
        expect(graphql_data_at(:project, :pipelines, :count)).to eq(1)
        expect(graphql_data_at(:project, :pipelines, :page_info, :end_cursor)).to be_present
        expect(graphql_data_at(:project, :pipelines, :page_info, :has_next_page)).to be false
      end
    end

    context 'when authenticating with a legacy read-only token' do
      let(:pat) { create(:personal_access_token, user: user, scopes: ['read_api']) }

      it_behaves_like 'a visible pipeline connection'
    end

    context 'when the token permits reading pipelines' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: Authz::Boundary.for(project),
          permissions: %w[read_project read_pipeline])
      end

      it_behaves_like 'a visible pipeline connection'
    end

    context 'with the types below a pipeline that skip granular token authorization' do
      let_it_be(:stage) { create(:ci_stage, pipeline: pipeline, project: project, name: 'test') }

      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      before_all do
        create(:ci_build, pipeline: pipeline, ci_stage: stage, name: 'rspec')
      end

      context 'with the job groups of a pipeline stage' do
        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_project, :read_pipeline, :read_pipeline_stage] do
          let(:boundary_object) { project }
          let(:fields) { 'nodes { stages { nodes { groups { nodes { name } } } } }' }
          let(:skipped_data_path) { [:project, :pipelines, :nodes, 0, :stages, :nodes, 0, :groups, :nodes, 0, :name] }
        end
      end
    end
  end

  describe 'TAGS and BRANCHES scope' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:branch_pipeline) { create(:ci_pipeline, project: project, ref: 'feature') }
    let_it_be(:tag_pipeline) { create(:ci_pipeline, project: project, ref: 'v1.0.0', tag: true) }

    let(:scope) { '' }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines(scope: #{scope}) {
              nodes {
                ref
              }
            }
          }
        }
      )
    end

    context 'when the scope is branch pipelines' do
      let(:scope) { 'BRANCHES' }

      it 'returns all branch pipelines' do
        post_graphql(query, current_user: user)

        expect(graphql_data_at(:project, :pipelines, :nodes, :ref))
          .to contain_exactly(eq(pipeline.ref), eq(branch_pipeline.ref))
      end
    end

    context 'when the scope is tag pipelines' do
      let(:scope) { 'TAGS' }

      it 'returns all tag pipelines' do
        post_graphql(query, current_user: user)

        expect(graphql_data_at(:project, :pipelines, :nodes, :ref)).to contain_exactly(eq(tag_pipeline.ref))
      end
    end
  end

  describe 'sha' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }

    let(:pipelines_graphql_data) { graphql_data.dig(*%w[project pipelines nodes]).first }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                fullSha: sha
                shortSha: sha(format: SHORT)
                alsoFull: sha(format: LONG)
              }
            }
          }
        }
      )
    end

    it 'returns all formats of the SHA' do
      post_graphql(query, current_user: user)

      expect(pipelines_graphql_data).to include(
        'fullSha' => eq(pipeline.sha),
        'alsoFull' => eq(pipeline.sha),
        'shortSha' => eq(pipeline.short_sha)
      )
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_pipeline] do
      let(:boundary_object) { project }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      before_all do
        project.add_developer(user)
      end
    end
  end

  describe 'commit summary fields' do
    let_it_be(:private_project) { create(:project, :repository, :private, public_builds: true) }
    let_it_be(:guest) { create(:user, guest_of: private_project) }
    let_it_be(:reporter) { create(:user, reporter_of: private_project) }
    let_it_be(:reporter_token) { create(:personal_access_token, user: reporter) }
    let_it_be(:commit, freeze: false) { private_project.commit }
    let_it_be(:pipeline) { create(:ci_pipeline, project: private_project, sha: commit.id) }

    let(:query) do
      %(
        query {
          project(fullPath: "#{private_project.full_path}") {
            pipelines {
              nodes {
                iid
                commitTitle
                commitAuthorName
                commitAuthorGravatar
                commit {
                  title
                  authorName
                  authorGravatar
                }
              }
            }
          }
        }
      )
    end

    let(:shared_tokens) { super() + [reporter_token] }

    def node_for(pipeline)
      graphql_data_at(:project, :pipelines, :nodes).find { |node| node['iid'] == pipeline.iid.to_s }
    end

    context 'when the user is a guest without permission to read code' do
      it 'returns the summary fields but not the commit' do
        post_graphql(query, current_user: guest)

        expect(graphql_errors).to be_nil
        expect(node_for(pipeline)).to eq(
          'iid' => pipeline.iid.to_s,
          'commitTitle' => commit.title,
          'commitAuthorName' => commit.author_name,
          'commitAuthorGravatar' => GravatarService.new.execute(commit.author_email, 40),
          'commit' => nil
        )
      end
    end

    context 'when the user is a reporter with permission to read code' do
      it 'returns the same values as the commit field' do
        post_graphql(query, current_user: reporter)

        expect(graphql_errors).to be_nil
        expect(node_for(pipeline)).to eq(
          'iid' => pipeline.iid.to_s,
          'commitTitle' => commit.title,
          'commitAuthorName' => commit.author_name,
          'commitAuthorGravatar' => GravatarService.new.execute(commit.author_email, 40),
          'commit' => {
            'title' => commit.title,
            'authorName' => commit.author_name,
            'authorGravatar' => GravatarService.new.execute(commit.author_email, 40)
          }
        )
      end
    end

    context 'when the user is anonymous' do
      it 'does not expose the private project' do
        post_graphql(query)

        expect(graphql_data_at(:project)).to be_nil
      end
    end

    context 'when the pipeline SHA is not in the repository' do
      let_it_be(:orphan_pipeline) do
        create(:ci_pipeline, project: private_project, sha: '0000000000000000000000000000000000000001')
      end

      it 'returns nil for the summary fields without an error' do
        post_graphql(query, current_user: guest)

        expect(graphql_errors).to be_nil
        expect(node_for(orphan_pipeline)).to include(
          'commitTitle' => nil,
          'commitAuthorName' => nil,
          'commitAuthorGravatar' => nil
        )
      end
    end

    describe 'Gitaly calls' do
      let(:summary_only_query) do
        %(
          query {
            project(fullPath: "#{private_project.full_path}") {
              pipelines {
                nodes {
                  commitTitle
                  commitAuthorName
                  commitAuthorGravatar
                }
              }
            }
          }
        )
      end

      # The request store is cleared when each request ends, so count real client calls instead.
      def gitaly_calls_for(graphql_query)
        calls = 0
        allow(Gitlab::GitalyClient).to receive(:call).and_wrap_original do |original, *args, **kwargs, &block|
          calls += 1
          original.call(*args, **kwargs, &block)
        end

        post_graphql(graphql_query, current_user: reporter)
        calls
      end

      before do
        post_graphql(summary_only_query, current_user: reporter)
      end

      def create_pipelines_for_other_commits
        private_project.repository.commits('master', limit: 3).drop(1).each do |other_commit|
          create(:ci_pipeline, project: private_project, sha: other_commit.id)
        end
      end

      it 'does not issue an additional Gitaly call per pipeline' do
        single_pipeline_calls = gitaly_calls_for(summary_only_query)

        create_pipelines_for_other_commits

        expect(gitaly_calls_for(summary_only_query)).to eq(single_pipeline_calls)
      end

      it 'shares the batched commit lookup with the commit field' do
        create_pipelines_for_other_commits

        expect(gitaly_calls_for(query)).to eq(gitaly_calls_for(summary_only_query))
      end
    end
  end

  describe 'duration fields' do
    let_it_be_with_reload(:pipeline) do
      create(:ci_pipeline, project: project)
    end

    let(:query_path) do
      [
        [:project, { full_path: project.full_path }],
        [:pipelines],
        [:nodes]
      ]
    end

    let(:query) do
      wrap_fields(query_graphql_path(query_path, 'queuedDuration duration'))
    end

    before do
      pipeline.update!(
        created_at: 1.minute.ago,
        started_at: 55.seconds.ago
      )
      create(:ci_build, :success, pipeline: pipeline, started_at: 55.seconds.ago, finished_at: 10.seconds.ago)
      pipeline.update_duration
      pipeline.save!

      post_graphql(query, current_user: user)
    end

    it 'includes the duration fields' do
      path = query_path.map(&:first)
      expect(graphql_data_at(*path, :queued_duration)).to eq [5.0]
      expect(graphql_data_at(*path, :duration)).to eq [45]
    end
  end

  describe '.name' do
    let(:query_path) do
      [
        [:project, { full_path: project.full_path }],
        [:pipelines],
        [:nodes]
      ]
    end

    let(:query) do
      wrap_fields(query_graphql_path(query_path, :name))
    end

    before_all do
      create(:ci_pipeline, project: project, name: 'Pipeline 1')
      create(:ci_pipeline, project: project)
    end

    it 'fetches the names' do
      post_graphql(query, current_user: user)

      expect(graphql_data_at(*query_path.map(&:first))).to contain_exactly(
        a_hash_including('name' => 'Pipeline 1'),
        a_hash_including('name' => nil)
      )
    end

    it 'fetches the names without an N+1' do
      first_user = create(:personal_access_token).user
      second_user = create(:personal_access_token).user

      control = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: first_user)
      end

      create_list(:ci_pipeline, 3, project: project, name: 'Extra pipeline')

      expect do
        post_graphql(query, current_user: second_user)
      end.not_to exceed_query_limit(control)
    end
  end

  describe '.stages' do
    let_it_be(:project) { create(:project) }
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:stage) { create(:ci_stage, pipeline: pipeline, project: project) }
    let_it_be(:other_stage) { create(:ci_stage, pipeline: pipeline, project: project, name: 'other') }

    let(:first_n) { var('Int') }
    let(:query_path) do
      [
        [:project, { full_path: project.full_path }],
        [:pipelines],
        [:nodes],
        [:stages, { first: first_n }],
        [:nodes]
      ]
    end

    let(:query) do
      with_signature([first_n], wrap_fields(query_graphql_path(query_path, :name)))
    end

    before_all do
      # see app/services/ci/ensure_stage_service.rb to explain why we use stage_id
      create(:ci_build, pipeline: pipeline, stage_id: stage.id, name: 'linux: [foo]')
      create(:ci_build, pipeline: pipeline, stage_id: stage.id, name: 'linux: [bar]')
      create(:ci_build, pipeline: pipeline, stage_id: other_stage.id, name: 'linux: [baz]')
    end

    it 'is present if the user has guest access' do
      project.add_guest(user)

      post_graphql(query, current_user: user)

      expect(graphql_data_at(:project, :pipelines, :nodes, :stages, :nodes, :name))
        .to contain_exactly(eq(stage.name), eq(other_stage.name))
    end

    it 'is present if the user has reporter access' do
      project.add_reporter(user)

      post_graphql(query, current_user: user)

      expect(graphql_data_at(:project, :pipelines, :nodes, :stages, :nodes, :name))
        .to contain_exactly(eq(stage.name), eq(other_stage.name))
    end

    describe '.groups' do
      let(:query_path) do
        [
          [:project, { full_path: project.full_path }],
          [:pipelines],
          [:nodes],
          [:stages],
          [:nodes],
          [:groups],
          [:nodes]
        ]
      end

      let(:query) do
        wrap_fields(query_graphql_path(query_path, :name))
      end

      it 'is present if the user has guest access' do
        project.add_guest(user)

        post_graphql(query, current_user: user)

        expect(graphql_data_at(:project, :pipelines, :nodes, :stages, :nodes, :groups, :nodes, :name))
          .to contain_exactly('linux', 'linux')
      end

      it 'is present if the user has reporter access' do
        project.add_reporter(user)

        post_graphql(query, current_user: user)

        expect(graphql_data_at(:project, :pipelines, :nodes, :stages, :nodes, :groups, :nodes, :name))
          .to contain_exactly('linux', 'linux')
      end
    end
  end

  describe '.job' do
    let(:first_n) { var('Int') }
    let(:query_path) do
      [
        [:project, { full_path: project.full_path }],
        [:pipelines],
        [:nodes],
        [:job, { name: 'Job 1' }]
      ]
    end

    let(:query) do
      wrap_fields(query_graphql_path(query_path, :status))
    end

    before_all do
      pipeline = create(:ci_pipeline, project: project)
      create(:ci_build, pipeline: pipeline, name: 'Job 1', status: :failed, retried: true)
      create(:ci_build, pipeline: pipeline, name: 'Job 1', status: :success)
    end

    it 'fetches the latest job with the given name' do
      post_graphql(query, current_user: user)
      expect(graphql_data_at(*query_path.map(&:first))).to contain_exactly a_hash_including(
        'status' => 'SUCCESS'
      )
    end
  end

  describe '.jobs' do
    let(:first_n) { var('Int') }
    let(:query_path) do
      [
        [:project, { full_path: project.full_path }],
        [:pipelines, { first: first_n }],
        [:nodes],
        [:jobs],
        [:nodes]
      ]
    end

    let(:query) do
      with_signature([first_n], wrap_fields(query_graphql_path(query_path, :name)))
    end

    before_all do
      pipeline = create(:ci_pipeline, project: project)
      create(:ci_build, pipeline: pipeline, name: 'Job 1')
      pipeline = create(:ci_pipeline, project: project)
      create(:ci_build, pipeline: pipeline, name: 'Job 2')
    end

    it 'limits the results' do
      post_graphql(query, current_user: user, variables: first_n.with(1))

      expect(graphql_data_at(*query_path.map(&:first))).to contain_exactly a_hash_including(
        'name' => 'Job 2'
      )
    end

    it 'fetches all results' do
      post_graphql(query, current_user: user)

      expect(graphql_data_at(*query_path.map(&:first))).to contain_exactly(
        a_hash_including('name' => 'Job 1'),
        a_hash_including('name' => 'Job 2')
      )
    end

    it 'fetches the jobs without an N+1' do
      first_user = create(:personal_access_token).user
      second_user = create(:personal_access_token).user

      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: first_user, variables: first_n.with(1))
      end

      # The control fetches one pipeline and this request fetches two, and each
      # pipeline's jobs are loaded with their own `p_ci_builds` query.
      # See https://gitlab.com/gitlab-org/gitlab/-/work_items/640423
      expect do
        post_graphql(query, current_user: second_user)
      end.not_to exceed_query_limit(control_count).with_threshold(1)
    end

    context 'when requesting jobDescription' do
      let(:query) do
        with_signature([first_n], wrap_fields(query_graphql_path(query_path, 'name jobDescription')))
      end

      it 'fetches the descriptions without an N+1', :request_store, :use_sql_query_cache, :aggregate_failures do
        pipeline = create(:ci_pipeline, project: project)
        create(:ci_build, pipeline: pipeline, options: { script: 'echo', description: 'Unit tests' })

        post_graphql(query, current_user: user)

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: user) }

        create_list(:ci_build, 3, pipeline: pipeline, options: { script: 'echo', description: 'Unit tests' })

        expect { post_graphql(query, current_user: user) }.not_to exceed_all_query_limit(control)
        expect(graphql_data_at(*query_path.map(&:first)).pluck('jobDescription').count('Unit tests')).to eq(4)
      end
    end
  end

  describe '.job_artifacts' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:pipeline_job_1) { create(:ci_build, pipeline: pipeline, name: 'Job 1') }
    let_it_be(:pipeline_job_artifact_1) { create(:ci_job_artifact, job: pipeline_job_1) }
    let_it_be(:pipeline_job_2) { create(:ci_build, pipeline: pipeline, name: 'Job 2') }
    let_it_be(:pipeline_job_artifact_2) { create(:ci_job_artifact, job: pipeline_job_2) }

    let(:path) { %i[project pipelines nodes jobArtifacts] }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                jobArtifacts {
                  name
                  downloadPath
                  fileType
                }
              }
            }
          }
        }
      )
    end

    before do
      post_graphql(query, current_user: user)
    end

    it_behaves_like 'a working graphql query'

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_pipeline, :download_job_artifact] do
      let(:boundary_object) { project }
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      before_all do
        project.add_developer(user)
      end
    end

    it 'returns the job_artifacts of a pipeline' do
      job_artifacts_graphql_data = graphql_data_at(*path).flatten

      expect(
        job_artifacts_graphql_data.map { |pip| pip['name'] }
      ).to contain_exactly(pipeline_job_artifact_1.filename, pipeline_job_artifact_2.filename)
    end

    it 'avoids N+1 queries' do
      first_user = create(:user)
      second_user = create(:user)

      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: first_user)
      end

      pipeline_2 = create(:ci_pipeline, project: project)
      pipeline_2_job_1 = create(:ci_build, pipeline: pipeline_2, name: 'Pipeline 2 Job 1')
      create(:ci_job_artifact, job: pipeline_2_job_1)
      pipeline_2_job_2 = create(:ci_build, pipeline: pipeline_2, name: 'Pipeline 2 Job 2')
      create(:ci_job_artifact, job: pipeline_2_job_2)

      expect do
        post_graphql(query, current_user: second_user)
      end.not_to exceed_query_limit(control_count)

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  describe 'errorMessages' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:error_message) { create(:ci_pipeline_message, pipeline: pipeline, content: 'error', severity: :error) }

    let(:pipelines_graphql_data) { graphql_data.dig(*%w[project pipelines nodes]).first }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                errorMessages {
                  nodes {
                    content
                  }
                }
              }
            }
          }
        }
      )
    end

    it 'returns pipeline errors' do
      post_graphql(query, current_user: user)

      expect(pipelines_graphql_data['errorMessages']['nodes']).to contain_exactly(
        a_hash_including('content' => 'error')
      )
    end

    it 'avoids N+1 queries' do
      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: create(:user))
      end

      pipeline_2 = create(:ci_pipeline, project: project)
      create(:ci_pipeline_message, pipeline: pipeline_2, content: 'error')

      expect do
        post_graphql(query, current_user: create(:user))
      end.not_to exceed_query_limit(control_count)
    end
  end

  describe 'warningMessages' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:warning_message) { create(:ci_pipeline_message, pipeline: pipeline, content: 'warning') }

    let(:pipelines_graphql_data) { graphql_data.dig(*%w[project pipelines nodes]).first }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                warningMessages {
                  nodes {
                    content
                  }
                }
              }
            }
          }
        }
      )
    end

    it 'returns pipeline warnings' do
      post_graphql(query, current_user: user)

      expect(pipelines_graphql_data['warningMessages']['nodes']).to contain_exactly(
        a_hash_including('content' => 'warning')
      )
    end

    it 'avoids N+1 queries' do
      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: create(:user))
      end

      pipeline_2 = create(:ci_pipeline, project: project)
      create(:ci_pipeline_message, pipeline: pipeline_2, content: 'warning')

      expect do
        post_graphql(query, current_user: create(:user))
      end.not_to exceed_query_limit(control_count)
    end
  end

  describe 'detailedStatus' do
    let_it_be(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                detailedStatus {
                  group
                }
              }
            }
          }
        }
      )
    end

    def create_pipeline_with_warnings
      create(:ci_pipeline, :success, project: project).tap do |pipeline|
        create(:ci_build, :failed, :allowed_to_fail, pipeline: pipeline)
      end
    end

    it 'batches the warning counts of the pipelines', :request_store, :use_sql_query_cache do
      create_pipeline_with_warnings
      post_graphql(query, current_user: user)

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: user) }

      2.times { create_pipeline_with_warnings }

      expect { post_graphql(query, current_user: user) }.to issue_same_number_of_queries_as(control)
      expect(graphql_data_at(:project, :pipelines, :nodes, :detailed_status, :group))
        .to all(eq('success-with-warnings'))
    end
  end

  describe '.jobs(securityReportTypes)' do
    let_it_be(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                jobs(securityReportTypes: [SAST]) {
                  nodes {
                    name
                  }
                }
              }
            }
          }
        }
      )
    end

    it 'fetches the jobs matching the report type filter' do
      pipeline = create(:ci_pipeline, project: project)
      create(:ci_build, :dast, name: 'DAST Job 1', pipeline: pipeline)
      create(:ci_build, :sast, name: 'SAST Job 1', pipeline: pipeline)

      post_graphql(query, current_user: user)

      expect(response).to have_gitlab_http_status(:ok)

      pipelines_data = graphql_data.dig('project', 'pipelines', 'nodes')

      job_names = pipelines_data.flat_map do |pipeline_data|
        jobs_data = pipeline_data.dig('jobs', 'nodes')
        jobs_data.map { |job_data| job_data['name'] }
      end

      expect(job_names).to contain_exactly('SAST Job 1')
    end
  end

  describe 'upstream' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project, user: user) }
    let_it_be(:upstream_project) { other_public_project }
    let_it_be(:upstream_pipeline) { create(:ci_pipeline, project: upstream_project, user: user) }

    let(:upstream_pipelines_graphql_data) { graphql_data.dig(*%w[project pipelines nodes]).first['upstream'] }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                upstream {
                  iid
                }
              }
            }
          }
        }
      )
    end

    before_all do
      create(:ci_sources_pipeline, source_pipeline: upstream_pipeline, pipeline: pipeline,
        source_job: create(:ci_build, pipeline: upstream_pipeline))
    end

    before do
      post_graphql(query, current_user: user)
    end

    it_behaves_like 'a working graphql query'

    it 'returns the upstream pipeline of a pipeline' do
      expect(upstream_pipelines_graphql_data['iid'].to_i).to eq(upstream_pipeline.iid)
    end

    context 'when fetching the upstream pipeline from the pipeline' do
      it 'avoids N+1 queries' do
        first_user = create(:user)
        second_user = create(:user)

        control_count = ActiveRecord::QueryRecorder.new do
          post_graphql(query, current_user: first_user)
        end

        pipeline_2 = create(:ci_pipeline, project: project, user: user)
        upstream_pipeline_2 = create(:ci_pipeline, project: upstream_project, user: user)
        create(:ci_sources_pipeline, source_pipeline: upstream_pipeline_2, pipeline: pipeline_2,
          source_job: create(:ci_build, pipeline: upstream_pipeline_2))
        pipeline_3 = create(:ci_pipeline, project: project, user: user)
        upstream_pipeline_3 = create(:ci_pipeline, project: upstream_project, user: user)
        create(:ci_sources_pipeline, source_pipeline: upstream_pipeline_3, pipeline: pipeline_3,
          source_job: create(:ci_build, pipeline: upstream_pipeline_3))

        expect do
          post_graphql(query, current_user: second_user)
        end.not_to exceed_query_limit(control_count)

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  describe 'manualVariables with a fine-grained personal access token', :aggregate_failures do
    include Ci::PipelineVariableHelpers

    let_it_be(:maintainer) { create(:user, maintainer_of: [project, private_project]) }
    let_it_be(:developer) { create(:user, developer_of: private_project) }
    let_it_be_with_reload(:private_pipeline) { create(:ci_pipeline, project: private_project) }
    let_it_be_with_reload(:public_pipeline) { create(:ci_pipeline, project: project) }
    let_it_be(:maintainer_token) { create_token(maintainer) }

    let(:user) { maintainer }
    let(:boundary_object) { private_project }
    let(:variable) { { 'key' => 'MANUAL_KEY', 'value' => 'MANUAL_VALUE' } }
    let(:request) do
      post_graphql(pipeline_query(boundary_object, requested_pipeline), token: { personal_access_token: pat })
    end

    let(:requested_pipeline) { private_pipeline }

    before do
      create_or_replace_pipeline_variables(private_pipeline, { key: 'MANUAL_KEY', value: 'MANUAL_VALUE' })
      create_or_replace_pipeline_variables(public_pipeline, { key: 'MANUAL_KEY', value: 'MANUAL_VALUE' })
    end

    def pipeline_query(requested_project, requested_pipeline, fields = 'manualVariables { nodes { key value } }')
      graphql_query_for(:project, { full_path: requested_project.full_path },
        query_graphql_field(:pipeline, { iid: requested_pipeline.iid.to_s }, "id #{fields}"))
    end

    def create_token(token_user)
      create(:granular_pat, user: token_user, boundary: Authz::Boundary.for(private_project),
        permissions: %w[read_project read_pipeline])
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_pipeline, :read_pipeline_variable]

    it 'returns the key and value to a token with Pipeline: Read' do
      post_graphql(pipeline_query(private_project, private_pipeline),
        token: { personal_access_token: maintainer_token })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :pipeline, :manual_variables, :nodes)).to contain_exactly(variable)
    end

    it 'keeps the value check for a user who cannot read the value' do
      post_graphql(pipeline_query(private_project, private_pipeline),
        token: { personal_access_token: create_token(developer) })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :pipeline, :manual_variables, :nodes))
        .to contain_exactly(variable.merge('value' => nil))
    end

    context 'when the variables are stored in the database' do
      let_it_be(:database_pipeline) { create(:ci_pipeline, project: private_project) }
      let_it_be(:database_variable) do
        create(:ci_pipeline_variable, pipeline: database_pipeline, key: 'MANUAL_KEY', value: 'MANUAL_VALUE')
      end

      it 'returns the key and value to a token with Pipeline: Read' do
        post_graphql(pipeline_query(private_project, database_pipeline),
          token: { personal_access_token: maintainer_token })

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:project, :pipeline, :manual_variables, :nodes)).to contain_exactly(variable)
      end
    end

    context 'when the project is public' do
      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:boundary_object) { project }
        let(:requested_pipeline) { public_pipeline }
        let(:parent_data_path) { %i[project pipeline id] }
        let(:field_data_path) { %i[project pipeline manual_variables nodes] + [0] }
      end
    end

    context 'when the token covers only the downstream project of a public upstream pipeline' do
      let(:fields) { 'upstream { id manualVariables { nodes { key value } } }' }
      let(:request) do
        post_graphql(pipeline_query(private_project, private_pipeline, fields), token: { personal_access_token: pat })
      end

      before_all do
        create(:ci_sources_pipeline, source_pipeline: public_pipeline, pipeline: private_pipeline,
          source_job: create(:ci_build, pipeline: public_pipeline))
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field',
        [:read_project, :read_pipeline] do
        let(:parent_data_path) { %i[project pipeline upstream id] }
        let(:field_data_path) { %i[project pipeline upstream manual_variables nodes] + [0] }
      end
    end
  end

  describe 'downstream' do
    let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project, user: user) }
    let_it_be_with_reload(:pipeline_2) { create(:ci_pipeline, project: project, user: user) }

    let_it_be(:downstream_project) { other_public_project }
    let_it_be(:downstream_pipeline_a) { create(:ci_pipeline, project: downstream_project, user: user) }
    let_it_be(:downstream_pipeline_b) { create(:ci_pipeline, project: downstream_project, user: user) }

    let(:pipelines_graphql_data) { graphql_data.dig(*%w[project pipelines nodes]) }

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                downstream {
                  nodes {
                    id
                    iid
                    path
                    cancelable
                    retryable
                    status: detailedStatus {
                      id
                      group
                      label
                      icon
                      text
                    }
                    sourceJob {
                      id
                      name
                      retried
                    }
                    project {
                      id
                      name
                      fullPath
                    }
                  }
                }
              }
            }
          }
        }
      )
    end

    before_all do
      create(:ci_sources_pipeline, source_pipeline: pipeline, source_job: create(:ci_build, pipeline: pipeline),
        pipeline: downstream_pipeline_a)
      create(:ci_sources_pipeline, source_pipeline: pipeline_2, source_job: create(:ci_build, pipeline: pipeline_2),
        pipeline: downstream_pipeline_b)
    end

    before do
      post_graphql(query, current_user: user)
    end

    it_behaves_like 'a working graphql query'

    it 'returns the downstream pipelines of a pipeline' do
      downstream_pipelines_graphql_data = pipelines_graphql_data.flat_map { |pip| pip['downstream']['nodes'] }

      expect(
        downstream_pipelines_graphql_data.map { |pip| pip['iid'].to_i }
      ).to contain_exactly(downstream_pipeline_a.iid, downstream_pipeline_b.iid)
    end

    context 'when fetching the downstream pipelines from the pipeline' do
      it 'avoids N+1 queries', :use_sql_query_cache, :request_store do
        # warm up
        post_graphql(query, current_user: user)

        control_count = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          post_graphql(query, current_user: user)
        end

        downstream_pipeline_2a = create(:ci_pipeline, project: downstream_project, user: user)
        create(:ci_sources_pipeline, source_pipeline: pipeline, source_job: create(:ci_build, pipeline: pipeline),
          pipeline: downstream_pipeline_2a)

        downsteam_pipeline_3a = create(:ci_pipeline, project: downstream_project, user: user)
        create(:ci_sources_pipeline, source_pipeline: pipeline, source_job: create(:ci_build, pipeline: pipeline),
          pipeline: downsteam_pipeline_3a)

        downstream_pipeline_2b = create(:ci_pipeline, project: downstream_project, user: user)
        create(:ci_sources_pipeline, source_pipeline: pipeline_2, source_job: create(:ci_build, pipeline: pipeline_2),
          pipeline: downstream_pipeline_2b)

        downsteam_pipeline_3b = create(:ci_pipeline, project: downstream_project, user: user)
        create(:ci_sources_pipeline, source_pipeline: pipeline_2, source_job: create(:ci_build, pipeline: pipeline_2),
          pipeline: downsteam_pipeline_3b)

        expect do
          post_graphql(query, current_user: user)
        end.to issue_same_number_of_queries_as(control_count)
      end
    end

    context 'with a retried trigger job and more downstream pipelines than the render cap' do
      let_it_be(:overflow_parent) { create(:ci_pipeline, project: project, user: user) }
      let_it_be(:visible_children) { create_list(:ci_pipeline, 4, project: downstream_project, user: user) }
      let_it_be(:superseded_child) { create(:ci_pipeline, project: downstream_project, user: user) }

      before_all do
        visible_children.each do |child|
          create(:ci_sources_pipeline,
            source_pipeline: overflow_parent, pipeline: child,
            source_job: create(:ci_bridge, pipeline: overflow_parent))
        end

        create(:ci_sources_pipeline,
          source_pipeline: overflow_parent, pipeline: superseded_child,
          source_job: create(:ci_bridge, :retried, pipeline: overflow_parent))
      end

      def downstream_data(first:)
        query = %(
          query {
            project(fullPath: "#{project.full_path}") {
              pipeline(iid: "#{overflow_parent.iid}") {
                downstream(first: #{first}) {
                  count
                  nodes { iid }
                }
              }
            }
          }
        )

        post_graphql(query, current_user: user)
        graphql_data.dig('project', 'pipeline', 'downstream')
      end

      it 'excludes the superseded downstream pipeline from nodes and count' do
        data = downstream_data(first: 10)

        expect(data['count']).to eq(visible_children.size)
        expect(data['nodes'].map { |node| node['iid'].to_i })
          .to match_array(visible_children.map(&:iid))
      end

      it 'counts all latest downstream pipelines even when nodes are capped (+N overflow)' do
        data = downstream_data(first: 3)

        expect(data['count']).to eq(visible_children.size)
        expect(data['nodes'].size).to eq(3)
      end
    end
  end

  shared_context 'with merge request pipelines' do
    let_it_be(:pipeline_1) do
      create(:ci_pipeline, :detached_merge_request_pipeline, user: user, merge_request: merge_request)
    end

    let_it_be(:pipeline_2) do
      create(:ci_pipeline, :detached_merge_request_pipeline, user: user, merge_request: merge_request)
    end
  end

  shared_examples 'avoids N+1 queries for merge_request-dependent fields' do
    it 'avoids N+1 queries', :clean_gitlab_redis_shared_state do
      # Warm up caches so the control and assertion run from the same baseline.
      post_graphql(query, current_user: user)

      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: user)
      end

      # Use a different merge_request to prevent Rails query cache from masking the N+1.
      another_merge_request = create(:merge_request, source_project: project, source_branch: 'fix')
      create(:ci_pipeline, :detached_merge_request_pipeline, user: user, merge_request: another_merge_request)

      expect do
        post_graphql(query, current_user: user)
      end.not_to exceed_query_limit(control_count)
    end
  end

  describe 'ref_path' do
    include_context 'with merge request pipelines'

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                refPath
              }
            }
          }
        }
      )
    end

    it_behaves_like 'avoids N+1 queries for merge_request-dependent fields'
  end

  describe 'type' do
    include_context 'with merge request pipelines'

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                type
              }
            }
          }
        }
      )
    end

    let(:pipelines_graphql_data) { graphql_data.dig(*%w[project pipelines nodes]).first }

    it 'returns the correct pipeline type' do
      post_graphql(query, current_user: user)

      expect(pipelines_graphql_data).to include(
        'type' => eq(pipeline_1.type)
      )
    end

    it_behaves_like 'avoids N+1 queries for merge_request-dependent fields'
  end

  describe 'filtering' do
    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines(updatedAfter: "#{updated_after_arg}", updatedBefore: "#{updated_before_arg}") {
              nodes {
                id
              }}}}
      )
    end

    context 'when filtered by updated_at' do
      let_it_be(:oldish_pipeline) { create(:ci_pipeline, project: project, updated_at: 3.days.ago) }
      let_it_be(:older_pipeline) { create(:ci_pipeline, project: project, updated_at: 10.days.ago) }

      let(:updated_after_arg) { 5.days.ago }
      let(:updated_before_arg) { 1.day.ago }

      before do
        post_graphql(query, current_user: user)
      end

      it_behaves_like 'a working graphql query'

      it 'accepts filter params' do
        pipeline_ids = graphql_data.dig('project', 'pipelines', 'nodes').map { |pipeline| pipeline.fetch('id') }

        expect(pipeline_ids).to match_array(oldish_pipeline.to_global_id.to_s)
      end
    end
  end

  describe 'merge_request_event_type' do
    include_context 'with merge request pipelines'

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                mergeRequestEventType
              }
            }
          }
        }
      )
    end

    it_behaves_like 'avoids N+1 queries for merge_request-dependent fields'
  end

  describe 'merge_request field' do
    include_context 'with merge request pipelines'

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                mergeRequest {
                  iid
                }
              }
            }
          }
        }
      )
    end

    it_behaves_like 'avoids N+1 queries for merge_request-dependent fields'

    it 'does not run more queries for merge requests by other authors', :request_store, :use_sql_query_cache do
      post_graphql(query, current_user: user)

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) { post_graphql(query, current_user: user) }

      other_merge_requests = %w[markdown improve/awesome].map do |branch|
        create(:merge_request, source_project: project, source_branch: branch, target_branch: 'master',
          author: create(:user)).tap do |other_merge_request|
          create(:ci_pipeline, :detached_merge_request_pipeline, user: user, merge_request: other_merge_request)
        end
      end

      expect { post_graphql(query, current_user: user) }.not_to exceed_all_query_limit(control)
      expect(graphql_data_at(:project, :pipelines, :nodes, :merge_request, :iid))
        .to match_array([merge_request, merge_request, *other_merge_requests].map { |mr| mr.iid.to_s })
    end
  end

  describe 'hasManualActions and hasScheduledActions' do
    let_it_be(:pipeline_with_manual) do
      create(:ci_pipeline, project: project, user: user, merge_request: merge_request)
    end

    let_it_be(:manual_build) { create(:ci_build, :manual, pipeline: pipeline_with_manual) }
    let_it_be(:pipeline_with_scheduled) do
      create(:ci_pipeline, project: project, user: user, merge_request: merge_request)
    end

    let_it_be(:scheduled_build) { create(:ci_build, :scheduled, pipeline: pipeline_with_scheduled) }
    let_it_be(:pipeline_with_neither) do
      create(:ci_pipeline, project: project, user: user, merge_request: merge_request)
    end

    let(:query) do
      %(
        query {
          project(fullPath: "#{project.full_path}") {
            pipelines {
              nodes {
                hasManualActions
                hasScheduledActions
              }
            }
          }
        }
      )
    end

    it 'avoids N+1 queries' do
      first_user = create(:user)
      second_user = create(:user)

      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: first_user)
      end

      pipeline_4 = create(:ci_pipeline, project: project, merge_request: merge_request)
      create(:ci_build, :manual, pipeline: pipeline_4)

      pipeline_5 = create(:ci_pipeline, project: project, merge_request: merge_request)
      create(:ci_build, :scheduled, pipeline: pipeline_5)

      expect do
        post_graphql(query, current_user: second_user)
      end.not_to exceed_query_limit(control_count)
    end

    it 'returns correct values for manual actions' do
      post_graphql(query, current_user: user)

      expect(graphql_data_at(:project, :pipelines, :nodes, :has_manual_actions)).to contain_exactly(false, false, true)
    end

    it 'returns correct values for scheduled actions' do
      post_graphql(query, current_user: user)

      expect(graphql_data_at(:project, :pipelines, :nodes,
        :has_scheduled_actions)).to contain_exactly(false, true, false)
    end
  end
end
