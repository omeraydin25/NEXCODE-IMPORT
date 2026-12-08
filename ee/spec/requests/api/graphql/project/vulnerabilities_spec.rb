# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.project(fullPath).vulnerabilities', feature_category: :vulnerability_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:vulnerability) { create(:vulnerability, :with_finding, project: project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:security_scan) { create(:security_scan, pipeline: pipeline) }
  let_it_be(:security_finding) do
    create(:security_finding,
      scan: security_scan,
      uuid: vulnerability.finding.uuid,
      severity: :high)
  end

  let_it_be(:flag) { create :vulnerabilities_flag, finding: vulnerability.vulnerability_finding }

  let(:query) do
    %(
      query {
        project(fullPath: "#{project.full_path}") {
          vulnerabilities {
            nodes {
              id
              severity
              flags {
                nodes {
                  id
                  status
                  description
                  confidenceScore
                  origin
                  createdAt
                  updatedAt
                }
              }
              latestFlag {
                id
                status
                description
                confidenceScore
                origin
                createdAt
                updatedAt
              }
              latestSecurityReportFinding {
                uuid
                severity
                originalSeverity
              }
            }
          }
        }
      }
    )
  end

  let(:vulnerabilities) { req.dig('project', 'vulnerabilities', 'nodes') }

  subject(:req) do
    post_graphql(query, current_user: user)
    graphql_data
  end

  context 'when the required features are enabled' do
    before do
      stub_licensed_features(security_dashboard: true)
    end

    context 'when the user has the correct permissions' do
      before_all do
        project.add_developer(user)
        # flag.update! origin: 'duo' # force updated_at
      end

      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :read_security_resource, anything).and_return(true)
      end

      it 'returns vulnerabilities with security findings' do
        expect(vulnerabilities).not_to be_blank
        expect(vulnerabilities.first['latestSecurityReportFinding']).not_to be_nil
      end

      it 'returns all the queried fields', :aggregate_failures do
        vulnerability_data = vulnerabilities.first

        expect(vulnerability_data['id']).not_to be_nil
        expect(vulnerability_data['severity']).not_to be_nil

        finding = vulnerability_data['latestSecurityReportFinding']
        expect(finding['uuid']).not_to be_nil
        expect(finding['severity']).not_to be_nil
        expect(finding['originalSeverity']).not_to be_nil

        flag_data = vulnerability_data['flags']['nodes'].first
        expect(flag_data['id']).not_to be_nil
        expect(flag_data['status']).not_to be_nil
        expect(flag_data['confidenceScore']).not_to be_nil
        expect(flag_data['origin']).not_to be_nil
        expect(flag_data['createdAt']).not_to be_nil
        expect(flag_data['updatedAt']).not_to be_nil

        latest_flag = vulnerability_data['latestFlag']
        expect(latest_flag['id']).not_to be_nil
        expect(latest_flag['status']).not_to be_nil
        expect(latest_flag['confidenceScore']).not_to be_nil
        expect(latest_flag['origin']).not_to be_nil
        expect(latest_flag['createdAt']).not_to be_nil
        expect(latest_flag['updatedAt']).not_to be_nil
      end

      describe 'trackedRefIds filter', :elastic do
        let_it_be(:tracked_ref) { create(:security_project_tracked_context, project: project) }
        let_it_be(:vulnerability_read) do
          create(:vulnerability_read, project: project, tracked_context: tracked_ref)
        end

        let_it_be(:other_tracked_ref) { create(:security_project_tracked_context, project: project) }
        let_it_be(:other_vulnerability_read) do
          create(:vulnerability_read, project: project, tracked_context: other_tracked_ref)
        end

        let(:query) do
          %(
            query {
              project(fullPath: "#{project.full_path}") {
                vulnerabilities(trackedRefIds: ["#{tracked_ref.to_global_id}"]) {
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
            other_vulnerability_read
          )

          ensure_elasticsearch_index!
        end

        it 'returns vulnerabilities from the tracked ref' do
          expect(vulnerabilities.pluck('id')).to contain_exactly(vulnerability_read.vulnerability.to_global_id.to_s)
        end

        it_behaves_like 'validates tracked ref filters'
      end

      describe 'malware filter combined with tracked refs', :elastic do
        let_it_be(:malware_default_ref) { create(:security_project_tracked_context, :default, project: project) }
        let_it_be(:malware_feature_ref) { create(:security_project_tracked_context, project: project) }

        let(:conflict_error) { 'The malware filter cannot be combined with non-default tracked refs.' }
        let(:filter_args) { 'malware: true, trackedRefsScope: ALL_REFS' }

        let(:query) do
          %(
            query {
              project(fullPath: "#{project.full_path}") {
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
        end

        context 'when combined with the ALL_REFS scope' do
          it 'returns an error' do
            req

            expect_graphql_errors_to_include(conflict_error)
          end
        end

        context 'when combined with a non-default tracked ref' do
          let(:filter_args) { %(malware: true, trackedRefIds: ["#{malware_feature_ref.to_global_id}"]) }

          it 'returns an error' do
            req

            expect_graphql_errors_to_include(conflict_error)
          end
        end

        context 'when combined with only default tracked refs' do
          let(:filter_args) { %(malware: true, trackedRefIds: ["#{malware_default_ref.to_global_id}"]) }

          it 'does not return an error' do
            req

            expect_graphql_errors_to_be_empty
          end
        end
      end

      describe 'security context filters', :elastic do
        let_it_be(:context_ref) { create(:security_project_tracked_context, :default, project: project) }
        let_it_be(:read_with_context) do
          create(:vulnerability_read, severity: :critical, project: project, tracked_context: context_ref)
        end

        let_it_be(:read_without_context) { create(:vulnerability_read, project: project, tracked_context: context_ref) }

        let_it_be(:security_context) do
          create(:security_ascp_security_context, project: project,
            security_boundary: %w[NETWORK_ACCESS USER_INPUT], authentication_model: 'true',
            authorization_model: 'elevated', data_sensitivity: 'false')
        end

        let_it_be(:component_link) do
          create(:vulnerability_finding_ascp_component_link, project: project,
            vulnerability_finding: read_with_context.vulnerability_occurrence,
            ascp_component: security_context.component)
        end

        let(:query) do
          %(
            query {
              project(fullPath: "#{project.full_path}") {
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
          'securityBoundary: [USER_INPUT]'          | [ref(:read_with_context)]
          'securityBoundary: [ISOLATED]'            | []
          'securityBoundary: [UNKNOWN]'             | [ref(:read_without_context)]
          'securityBoundary: [ISOLATED, UNKNOWN]'   | [ref(:read_without_context)]
          'securityBoundary: [USER_INPUT, UNKNOWN]' | [ref(:read_with_context), ref(:read_without_context)]
          'authentication: [REQUIRED]'              | [ref(:read_with_context)]
          'authentication: [NOT_REQUIRED, UNKNOWN]' | [ref(:read_without_context)]
          'authorization: [ELEVATED]'               | [ref(:read_with_context)]
          'authorization: [STANDARD]'               | []
          'sensitiveData: [NOT_SENSITIVE, UNKNOWN]' | [ref(:read_with_context), ref(:read_without_context)]
          'sensitiveData: [SENSITIVE]'              | []
        end

        with_them do
          it 'returns the matching vulnerabilities' do
            req

            expect_graphql_errors_to_be_empty
            expect(vulnerabilities.pluck('id'))
              .to match_array(expected_reads.map { |read| read.vulnerability.to_global_id.to_s })
          end
        end

        context 'when the `vulnerability_report_security_context_filters` feature flag is disabled' do
          let(:filter_args) { 'securityBoundary: [USER_INPUT]' }

          before do
            stub_feature_flags(vulnerability_report_security_context_filters: false)
          end

          it 'returns an error' do
            req

            expect_graphql_errors_to_include('The security context filters are not available.')
          end
        end

        context 'with vulnerabilitySeveritiesCount' do
          let(:query) do
            %(
              query {
                project(fullPath: "#{project.full_path}") {
                  vulnerabilitySeveritiesCount(#{filter_args}) {
                    critical
                    high
                  }
                }
              }
            )
          end

          where(:filter_args, :expected_counts) do
            'securityBoundary: [USER_INPUT]' | { 'critical' => 1, 'high' => 0 }
            'securityBoundary: [UNKNOWN]'    | { 'critical' => 0, 'high' => 1 }
            'authentication: [REQUIRED]'     | { 'critical' => 1, 'high' => 0 }
            'authorization: [ELEVATED]'      | { 'critical' => 1, 'high' => 0 }
            'sensitiveData: [NOT_SENSITIVE]' | { 'critical' => 1, 'high' => 0 }
          end

          with_them do
            it 'counts only the matching vulnerabilities' do
              req

              expect_graphql_errors_to_be_empty
              expect(req.dig('project', 'vulnerabilitySeveritiesCount')).to eq(expected_counts)
            end
          end
        end
      end

      describe 'trackedRefsScope filter', :elastic do
        let_it_be(:default_branch_ref) { create(:security_project_tracked_context, :default, project: project) }
        let_it_be(:default_read) do
          create(:vulnerability_read, project: project, tracked_context: default_branch_ref)
        end

        let_it_be(:feature_ref) { create(:security_project_tracked_context, project: project) }
        let_it_be(:feature_read) do
          create(:vulnerability_read, project: project, tracked_context: feature_ref)
        end

        let(:scope_value) { 'DEFAULT_BRANCHES' }

        let(:query) do
          %(
            query {
              project(fullPath: "#{project.full_path}") {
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
            feature_read
          )

          ensure_elasticsearch_index!
        end

        it_behaves_like 'validates tracked ref filters'

        where(:scope_value, :expected_reads) do
          'DEFAULT_BRANCHES' | [ref(:default_read)]
          'ALL_REFS'         | [ref(:default_read), ref(:feature_read)]
        end

        using RSpec::Parameterized::TableSyntax

        with_them do
          it 'returns vulnerabilities as expected' do
            req

            expected_gids = expected_reads.map do |read|
              read.vulnerability.to_global_id.to_s
            end

            expect(vulnerabilities.pluck('id')).to match_array(expected_gids)
          end
        end

        context 'with no filter' do
          let(:query) do
            %(
            query {
              project(fullPath: "#{project.full_path}") {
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
            req

            default_gid = default_read.vulnerability.to_global_id.to_s
            expect(vulnerabilities.pluck('id')).to contain_exactly(default_gid)
          end
        end
      end

      describe 'securityAttributesFilters filter' do
        let(:filters) do
          %([{ operator: IS_ONE_OF, attributes: ["gid://gitlab/Security::Attribute/#{non_existing_record_id}"] }])
        end

        let(:query) do
          %(
            query {
              project(fullPath: "#{project.full_path}") {
                vulnerabilities(securityAttributesFilters: #{filters}) {
                  nodes {
                    id
                  }
                }
              }
            }
          )
        end

        context 'when advanced vulnerability management is available' do
          before do
            stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
          end

          it 'returns an argument error' do
            req

            expect_graphql_errors_to_include('The security_attributes_filters filter is not available.')
          end
        end
      end

      describe 'dueDateWildcard filter', :elastic do
        let_it_be(:due_vulnerability) { create(:vulnerability, :with_finding, project: project) }
        let_it_be(:due_date) { create(:vulnerability_finding_due_date, finding: due_vulnerability.finding) }
        let_it_be(:no_due_date_vulnerability) { create(:vulnerability, :with_finding, project: project) }

        let(:query) do
          %(
            query {
              project(fullPath: "#{project.full_path}") {
                vulnerabilities(dueDateWildcard: NONE) {
                  nodes {
                    id
                  }
                }
              }
            }
          )
        end

        before_all do
          [due_vulnerability, no_due_date_vulnerability].each do |vulnerability|
            vulnerability.vulnerability_read.update!(vulnerability_occurrence: vulnerability.finding)
          end
        end

        before do
          stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)

          Elastic::ProcessBookkeepingService.track!(
            due_vulnerability.vulnerability_read,
            no_due_date_vulnerability.vulnerability_read
          )

          ensure_elasticsearch_index!
        end

        it 'returns only vulnerabilities without a due date' do
          expect(vulnerabilities.pluck('id')).to contain_exactly(no_due_date_vulnerability.to_global_id.to_s)
        end

        context 'when the `vulnerability_due_date_filter` feature flag is disabled' do
          before do
            stub_feature_flags(vulnerability_due_date_filter: false)
          end

          it 'returns an argument error' do
            req

            expect_graphql_errors_to_include('The due date filter is not available.')
          end
        end
      end
    end

    context 'when user is not a member of the project' do
      let(:non_member_user) { create(:user) }

      subject(:req) do
        post_graphql(query, current_user: non_member_user)
        graphql_data
      end

      it 'returns no vulnerabilities' do
        expect(vulnerabilities).to be_blank
      end
    end
  end

  context 'when the required features are disabled' do
    before do
      stub_licensed_features(security_dashboard: false)
    end

    it 'returns no vulnerabilities' do
      expect(vulnerabilities).to be_blank
    end
  end
end
