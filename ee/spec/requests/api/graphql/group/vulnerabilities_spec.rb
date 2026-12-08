# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Vulnerabilities through GroupQuery', feature_category: :vulnerability_management do
  include GraphqlHelpers

  describe 'Querying vulnerabilities with `archivalInformation` field' do
    let_it_be(:current_user) { create(:user) }
    let_it_be(:top_level_group) { create(:group) }
    let_it_be(:sub_group_1) { create(:group, parent: top_level_group) }
    let_it_be(:sub_group_2) { create(:group, parent: top_level_group) }

    let_it_be(:project_1) { create(:project, :public, group: top_level_group) }
    let_it_be(:project_2) { create(:project, :public, group: sub_group_1) }
    let_it_be(:project_3) { create(:project, :public, group: sub_group_2) }

    let!(:vulnerability_1) { create(:vulnerability, :with_read, project: project_1) }
    let!(:vulnerability_2) { create(:vulnerability, :with_read, project: project_2, updated_at: 14.months.ago) }
    let!(:vulnerability_3) { create(:vulnerability, :with_read, project: project_3) }

    let(:vulnerabilities_returned) { graphql_data.dig('group', 'vulnerabilities', 'nodes') }

    let(:fields) do
      <<~QUERY
        nodes {
          id
          archivalInformation {
            aboutToBeArchived
            expectedToBeArchivedOn
          }
        }
      QUERY
    end

    let(:query) do
      graphql_query_for(
        :group,
        { full_path: top_level_group.full_path },
        query_graphql_field(:vulnerabilities, fields)
      )
    end

    def execute_graphql_query
      post_graphql(query, current_user: current_user)
    end

    subject(:execute) { execute_graphql_query }

    before do
      stub_licensed_features(security_dashboard: true)

      stub_feature_flags(vulnerability_archival: true)
    end

    context 'when the user is not member of the group' do
      it 'does not return any data' do
        execute_graphql_query

        expect(vulnerabilities_returned).to be_empty
      end
    end

    context 'when the user is a member of the group' do
      before_all do
        top_level_group.add_maintainer(current_user)
      end

      describe 'archival' do
        around do |example|
          travel_to('2025-04-02') { example.run }
        end

        it 'returns the `aboutToBeArchived` information' do
          execute_graphql_query

          expect(vulnerabilities_returned).to match_array([
            {
              'id' => vulnerability_1.to_global_id.to_s,
              'archivalInformation' => { 'aboutToBeArchived' => false, 'expectedToBeArchivedOn' => '2026-05-01' }
            },
            {
              'id' => vulnerability_2.to_global_id.to_s,
              'archivalInformation' => { 'aboutToBeArchived' => true, 'expectedToBeArchivedOn' => '2025-05-01' }
            },
            {
              'id' => vulnerability_3.to_global_id.to_s,
              'archivalInformation' => { 'aboutToBeArchived' => false, 'expectedToBeArchivedOn' => '2026-05-01' }
            }
          ])
        end
      end

      describe 'trackedRefIds filter', :elastic do
        let_it_be(:tracked_ref) { create(:security_project_tracked_context, project: project_1) }
        let_it_be(:vulnerability_read) do
          create(:vulnerability_read, project: project_1, tracked_context: tracked_ref)
        end

        let_it_be(:tracked_ref_on_different_project) { create(:security_project_tracked_context, project: project_2) }
        let_it_be(:vulnerability_read_on_different_project) do
          create(:vulnerability_read, project: project_2, tracked_context: tracked_ref_on_different_project)
        end

        let_it_be(:out_of_scope_ref) { create(:security_project_tracked_context, project: project_1) }
        let_it_be(:out_of_scope_read) do
          create(:vulnerability_read, project: project_1, tracked_context: out_of_scope_ref)
        end

        let(:query) do
          %(
            query {
              group(fullPath: "#{top_level_group.full_path}") {
                vulnerabilities(trackedRefIds: [
                  "#{tracked_ref.to_global_id}",
                  "#{tracked_ref_on_different_project.to_global_id}"
                ]) {
                  nodes {
                    id
                  }
                }
              }
            }
          )
        end

        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

          Elastic::ProcessBookkeepingService.track!(
            vulnerability_read,
            vulnerability_read_on_different_project,
            out_of_scope_read
          )

          ensure_elasticsearch_index!
        end

        it 'returns vulnerabilities from the tracked ref' do
          execute_graphql_query

          expected_gids = [vulnerability_read, vulnerability_read_on_different_project].map do |read|
            read.vulnerability.to_global_id.to_s
          end

          expect(vulnerabilities_returned.pluck('id')).to match_array(expected_gids)
        end

        it_behaves_like 'validates tracked ref filters'
      end

      describe 'trackedRefsScope filter', :elastic do
        let_it_be(:default_branch_ref) { create(:security_project_tracked_context, :default, project: project_1) }
        let_it_be(:default_read) do
          create(:vulnerability_read, project: project_1, tracked_context: default_branch_ref)
        end

        let_it_be(:tracked_ref_on_different_project) { create(:security_project_tracked_context, project: project_2) }
        let_it_be(:vulnerability_read_on_different_project) do
          create(:vulnerability_read, project: project_2, tracked_context: tracked_ref_on_different_project)
        end

        let_it_be(:feature_ref) { create(:security_project_tracked_context, project: project_1) }
        let_it_be(:feature_read) do
          create(:vulnerability_read, project: project_1, tracked_context: feature_ref)
        end

        let(:scope_value) { 'DEFAULT_BRANCHES' }

        let(:query) do
          %(
            query {
              group(fullPath: "#{top_level_group.full_path}") {
                vulnerabilities(trackedRefsScope: #{scope_value}) {
                  nodes {
                    id
                  }
                }
              }
            }
          )
        end

        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

          Elastic::ProcessBookkeepingService.track!(
            default_read,
            vulnerability_read_on_different_project,
            feature_read
          )

          ensure_elasticsearch_index!
        end

        it_behaves_like 'validates tracked ref filters'

        where(:scope_value, :expected_reads) do
          'DEFAULT_BRANCHES' | [ref(:default_read)]
          'ALL_REFS'         | [ref(:default_read), ref(:vulnerability_read_on_different_project), ref(:feature_read)]
        end

        using RSpec::Parameterized::TableSyntax

        with_them do
          it 'returns vulnerabilities as expected' do
            execute_graphql_query

            expected_gids = expected_reads.map do |read|
              read.vulnerability.to_global_id.to_s
            end

            expect(vulnerabilities_returned.pluck('id')).to match_array(expected_gids)
          end
        end

        context 'with no filter' do
          let(:query) do
            %(
            query {
              group(fullPath: "#{top_level_group.full_path}") {
                vulnerabilities {
                  nodes {
                    id
                  }
                }
              }
            }
          )
          end

          it 'returns vulnerabilities as expected' do
            execute_graphql_query

            default_gid = default_read.vulnerability.to_global_id.to_s
            expect(vulnerabilities_returned.pluck('id')).to contain_exactly(default_gid)
          end
        end
      end

      describe 'security context filters', :elastic do
        let_it_be(:project_1_ref) { create(:security_project_tracked_context, :default, project: project_1) }
        let_it_be(:project_2_ref) { create(:security_project_tracked_context, :default, project: project_2) }
        let_it_be(:read_with_context) do
          create(:vulnerability_read, severity: :critical, project: project_1, tracked_context: project_1_ref)
        end

        let_it_be(:read_without_context) do
          create(:vulnerability_read, project: project_2, tracked_context: project_2_ref)
        end

        let_it_be(:security_context) do
          create(:security_ascp_security_context, project: project_1, security_boundary: %w[ISOLATED],
            authentication_model: 'false', authorization_model: 'standard', data_sensitivity: 'true')
        end

        let_it_be(:component_link) do
          create(:vulnerability_finding_ascp_component_link, project: project_1,
            vulnerability_finding: read_with_context.vulnerability_occurrence,
            ascp_component: security_context.component)
        end

        let(:query) do
          %(
            query {
              group(fullPath: "#{top_level_group.full_path}") {
                vulnerabilities(#{filter_args}) {
                  nodes {
                    id
                  }
                }
              }
            }
          )
        end

        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

          Elastic::ProcessBookkeepingService.track!(read_with_context, read_without_context)
          ensure_elasticsearch_index!
        end

        using RSpec::Parameterized::TableSyntax

        where(:filter_args, :expected_reads) do
          'securityBoundary: [ISOLATED]'                            | [ref(:read_with_context)]
          'securityBoundary: [UNKNOWN]'                             | [ref(:read_without_context)]
          'authentication: [NOT_REQUIRED]'                          | [ref(:read_with_context)]
          'authentication: [UNKNOWN]'                               | [ref(:read_without_context)]
          'authorization: [STANDARD]'                               | [ref(:read_with_context)]
          'sensitiveData: [SENSITIVE]'                              | [ref(:read_with_context)]
          'sensitiveData: [NOT_SENSITIVE]'                          | []
          'sensitiveData: [SENSITIVE], securityBoundary: [UNKNOWN]' | []
        end

        with_them do
          it 'returns the matching vulnerabilities' do
            execute_graphql_query

            expect_graphql_errors_to_be_empty
            expect(vulnerabilities_returned.pluck('id'))
              .to match_array(expected_reads.map { |read| read.vulnerability.to_global_id.to_s })
          end
        end

        context 'with vulnerabilitySeveritiesCount' do
          let(:query) do
            %(
              query {
                group(fullPath: "#{top_level_group.full_path}") {
                  vulnerabilitySeveritiesCount(securityBoundary: [ISOLATED]) {
                    critical
                    high
                  }
                }
              }
            )
          end

          it 'counts only the matching vulnerabilities' do
            execute_graphql_query

            expect_graphql_errors_to_be_empty
            expect(graphql_data.dig('group', 'vulnerabilitySeveritiesCount')).to eq('critical' => 1, 'high' => 0)
          end
        end
      end

      describe 'securityAttributesFilters filter' do
        let_it_be(:category) { create(:security_category, namespace: top_level_group) }
        let_it_be(:attribute) { create(:security_attribute, security_category: category, namespace: top_level_group) }

        let_it_be(:other_attribute) do
          create(:security_attribute, security_category: category, namespace: top_level_group)
        end

        let_it_be(:unassigned_attribute) do
          create(:security_attribute, security_category: category, namespace: top_level_group)
        end

        let_it_be(:project_1_attribute) do
          create(:project_to_security_attribute, project: project_1, security_attribute: attribute,
            traversal_ids: project_1.namespace.traversal_ids)
        end

        let_it_be(:project_2_attribute) do
          create(:project_to_security_attribute, project: project_2, security_attribute: other_attribute,
            traversal_ids: project_2.namespace.traversal_ids)
        end

        let(:operator) { 'IS_ONE_OF' }
        let(:filtered_attribute) { attribute }
        let(:filters) { %([{ operator: #{operator}, attributes: ["#{filtered_attribute.to_global_id}"] }]) }
        let(:project_filter) { '' }

        let(:query) do
          %(
            query {
              group(fullPath: "#{top_level_group.full_path}") {
                vulnerabilities(securityAttributesFilters: #{filters}#{project_filter}) {
                  nodes {
                    id
                  }
                }
              }
            }
          )
        end

        def returned_ids
          vulnerabilities_returned.pluck('id')
        end

        def gids_of(*vulnerabilities)
          vulnerabilities.map { |vulnerability| vulnerability.to_global_id.to_s }
        end

        context 'when advanced vulnerability management is available', :elastic do
          before do
            stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

            Elastic::ProcessBookkeepingService.track!(
              vulnerability_1.vulnerability_read,
              vulnerability_2.vulnerability_read,
              vulnerability_3.vulnerability_read
            )

            ensure_elasticsearch_index!
          end

          it 'returns the vulnerabilities of projects that have the attribute' do
            expect(Gitlab::Search::Client).to receive(:execute_search).and_call_original

            execute_graphql_query

            expect_graphql_errors_to_be_empty
            expect(returned_ids).to match_array(gids_of(vulnerability_1))
          end

          context 'with the IS_NOT_ONE_OF operator' do
            let(:operator) { 'IS_NOT_ONE_OF' }

            # The shared filter service only returns projects that carry at least one attribute.
            it 'returns the vulnerabilities of projects that carry other attributes' do
              execute_graphql_query

              expect_graphql_errors_to_be_empty
              expect(returned_ids).to match_array(gids_of(vulnerability_2))
            end
          end

          context 'with an attribute that is not assigned to any project' do
            let(:filtered_attribute) { unassigned_attribute }

            it 'returns no vulnerabilities' do
              execute_graphql_query

              expect_graphql_errors_to_be_empty
              expect(returned_ids).to be_empty
            end
          end

          context 'when combined with a projectId filter' do
            let(:project_filter) { %(, projectId: ["#{project_1.id}", "#{project_2.id}"]) }

            it 'returns the vulnerabilities of projects matching both filters' do
              execute_graphql_query

              expect_graphql_errors_to_be_empty
              expect(returned_ids).to match_array(gids_of(vulnerability_1))
            end
          end

          context 'when combined with a projectId filter that shares no project with the attribute' do
            let(:project_filter) { %(, projectId: ["#{project_2.id}"]) }

            it 'returns no vulnerabilities' do
              execute_graphql_query

              expect_graphql_errors_to_be_empty
              expect(returned_ids).to be_empty
            end
          end
        end

        context 'when advanced vulnerability management is not available' do
          it 'returns an argument error' do
            execute_graphql_query

            expect_graphql_errors_to_include('Require advanced vulnerability management to be enabled!')
          end
        end

        context 'with more filters than allowed' do
          let(:filters) do
            entry = %({ operator: IS_ONE_OF, attributes: ["#{attribute.to_global_id}"] })
            entries = Array.new(Resolvers::VulnerabilityFilterable::MAX_SECURITY_ATTRIBUTE_FILTERS + 1) { entry }

            "[#{entries.join(', ')}]"
          end

          it 'returns a length error' do
            execute_graphql_query

            expect_graphql_errors_to_include(/is too long \(maximum is 20\)/)
          end
        end
      end

      it 'does not cause N+1 query issue' do
        execute_graphql_query

        queries_recorded = ActiveRecord::QueryRecorder.new(skip_cached: false) { execute_graphql_query }

        new_project = create(:project, group: sub_group_2)
        create(:vulnerability, :with_read, project: new_project)

        # 4 -> 5: resolving project access checks each project's memberships and shares (!263759).
        expect { execute_graphql_query }.to issue_same_number_of_queries_as(queries_recorded).with_threshold(5)
      end
    end
  end
end
