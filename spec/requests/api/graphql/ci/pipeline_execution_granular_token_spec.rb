# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Reading pipeline execution data with a fine-grained personal access token',
  feature_category: :continuous_integration do
  include GraphqlHelpers

  let_it_be(:project) { create(:project, :private, :repository) }
  let_it_be(:user) { create(:user, maintainer_of: project) }
  let_it_be(:pipeline) do
    create(:ci_pipeline, :success, project: project, ref: project.default_branch,
      sha: project.repository.commit.sha, user: user)
  end

  let_it_be(:rspec_build) do
    create(:ci_build, :test_reports, :success, pipeline: pipeline, project: project, name: 'rspec')
  end

  let_it_be(:traced_build) { create(:ci_build, :trace_artifact, :success, pipeline: pipeline, project: project) }

  let(:boundary_object) { project }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before_all do
    create(:ci_build_report_result, build: rspec_build, project: project)
    create(:ci_pipeline_message, pipeline: pipeline, content: 'an error', severity: :error)
    create(:ci_pipeline_message, pipeline: pipeline, content: 'a warning', severity: :warning)

    suite = rspec_build.collect_test_reports!(::Gitlab::Ci::Reports::TestReport.new)
      .get_suite(rspec_build.test_suite_name)
    suite.failed.each_value do |test_case|
      unit_test = create(:ci_unit_test, project: project, suite_name: test_case.suite_name,
        name: test_case.name.truncate(::Ci::UnitTest::MAX_NAME_SIZE), key_hash: test_case.key)
      create(:ci_unit_test_failure, build: rspec_build, unit_test: unit_test, failed_at: 1.day.ago)
    end
  end

  def project_query(fields)
    graphql_query_for(:project, { full_path: project.full_path }, "id #{fields}")
  end

  def pipeline_query(fields)
    project_query(query_graphql_field(:pipeline, { iid: pipeline.iid.to_s }, "id #{fields}"))
  end

  describe 'Pipeline.testReportSummary' do
    let(:query) do
      pipeline_query('testReportSummary { total { count } testSuites { nodes { name } } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline_test_report_summary] do
      let(:skipped_data_path) { %i[project pipeline test_report_summary] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline_test_report_summary] do
      let(:skipped_data_path) { %i[project pipeline test_report_summary total count] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline_test_report_summary] do
      let(:skipped_data_path) { %i[project pipeline test_report_summary test_suites nodes] + [0, :name] }
    end
  end

  describe 'Pipeline.testSuite' do
    let(:query) do
      pipeline_query(query_graphql_field(:test_suite, { build_ids: [rspec_build.id.to_s] },
        'name testCases { nodes { name recentFailures { count } } }'))
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline_test_report] do
      let(:skipped_data_path) { %i[project pipeline test_suite name] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline_test_report] do
      let(:skipped_data_path) { %i[project pipeline test_suite test_cases nodes] + [0, :name] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline_test_report] do
      let(:skipped_data_path) { %i[project pipeline test_suite test_cases nodes recent_failures] }
    end

    it 'returns the recent failures of a failed test case to a token with Pipeline: Read' do
      token = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
        permissions: %w[read_project read_pipeline])

      post_graphql(query, token: { personal_access_token: token })

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :pipeline, :test_suite, :test_cases, :nodes, :recent_failures))
        .to include({ 'count' => 1 })
    end
  end

  describe 'Pipeline.errorMessages and Pipeline.warningMessages' do
    let(:query) { pipeline_query('errorMessages { nodes { content } } warningMessages { nodes { content } }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project pipeline error_messages nodes] + [0, :content] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project pipeline warning_messages nodes] + [0, :content] }
    end
  end

  describe 'Pipeline.userPermissions' do
    let(:query) { pipeline_query('userPermissions { updatePipeline }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project pipeline user_permissions update_pipeline] }
    end
  end

  describe 'Project.pipelineCounts' do
    let(:query) { project_query('pipelineCounts { all }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_pipeline] do
      let(:skipped_data_path) { %i[project pipeline_counts all] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project pipeline_counts] }
    end
  end

  describe 'pipeline schedules' do
    let_it_be(:schedule) { create(:ci_pipeline_schedule, project: project, owner: user) }

    describe 'Project.pipelineScheduleStatusCounts' do
      let(:query) { project_query('pipelineScheduleStatusCounts { active }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_pipeline_schedule] do
        let(:skipped_data_path) { %i[project pipeline_schedule_status_counts active] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project id] }
        let(:field_data_path) { %i[project pipeline_schedule_status_counts] }
      end
    end

    describe 'PipelineSchedule.userPermissions' do
      let(:query) { project_query('pipelineSchedules { nodes { userPermissions { updatePipelineSchedule } } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_pipeline_schedule] do
        let(:skipped_data_path) do
          %i[project pipeline_schedules nodes] + [0, :user_permissions, :update_pipeline_schedule]
        end
      end
    end
  end

  describe 'Project.ciTemplate' do
    let(:query) do
      project_query(query_graphql_field(:ci_template, { name: 'Android' }, 'name'))
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_template] do
      let(:skipped_data_path) { %i[project ci_template name] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project id] }
      let(:field_data_path) { %i[project ci_template] }
    end
  end

  describe 'Environment.userPermissions' do
    let_it_be(:environment) { create(:environment, project: project) }

    let(:query) do
      project_query(query_graphql_field(:environment, { name: environment.name },
        'userPermissions { updateEnvironment }'))
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_environment] do
      let(:skipped_data_path) { %i[project environment user_permissions update_environment] }
    end
  end

  describe 'CiJob.userPermissions and CiJob.trace' do
    let(:query) do
      project_query(query_graphql_field(:job, { id: traced_build.to_global_id.to_s },
        'userPermissions { readBuild } trace { htmlSummary }'))
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job] do
      let(:skipped_data_path) { %i[project job user_permissions read_build] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_job] do
      let(:skipped_data_path) { %i[project job trace html_summary] }
    end
  end

  describe 'CiRunner.userPermissions' do
    let_it_be(:runner) { create(:ci_runner, :project, projects: [project]) }

    let(:query) do
      graphql_query_for(:runner, { id: runner.to_global_id.to_s }, 'id userPermissions { readRunner }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type', :read_runner do
      let(:skipped_data_path) { %i[runner user_permissions read_runner] }
    end
  end
end
