# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Pipelines list Integration (GraphQL fixtures)', type: :request,
  feature_category: :continuous_integration do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include ProjectForksHelper

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, path: 'pipelines-list-group') }
  let_it_be(:project, freeze: false) do
    create(:project, :repository, group: group, path: 'pipelines-list-project', developers: user)
  end

  let_it_be(:jenkins_project, freeze: false) do
    create(:project, :custom_repo, group: group, path: 'pipelines-list-jenkins-project', developers: user,
      files: { 'Jenkinsfile' => 'pipeline {}' })
  end

  let_it_be_with_reload(:running_pipeline) do
    create(:ci_pipeline, :running, project: project, ref: 'master', sha: project.commit.id, user: user)
  end

  let_it_be_with_reload(:failed_pipeline) do
    create(:ci_pipeline, :failed, project: project, ref: 'master', sha: project.commit.id, user: user)
  end

  let_it_be(:running_build) { create(:ci_build, :running, pipeline: running_pipeline, name: 'running-job') }
  let_it_be(:failed_pipeline_build_stage) do
    create(:ci_stage, pipeline: failed_pipeline, name: 'build', position: 0, status: 'success')
  end

  let_it_be(:failed_pipeline_test_stage) do
    create(:ci_stage, pipeline: failed_pipeline, name: 'test', position: 1, status: 'failed')
  end

  let_it_be(:passed_build) do
    create(:ci_build, :success, pipeline: failed_pipeline, ci_stage: failed_pipeline_build_stage, name: 'build-job')
  end

  let_it_be(:failed_build) do
    create(:ci_build, :failed, pipeline: failed_pipeline, ci_stage: failed_pipeline_test_stage, name: 'failed-job')
  end

  base_output_path = 'graphql/ci/pipelines_list/integration/'
  queries_path = 'ci/pipelines_page/graphql/queries/'
  mutations_path = 'ci/pipelines_page/graphql/mutations/'

  before do
    sign_in(user)
  end

  def run_graphql(file, variables)
    post_graphql(get_graphql_query_as_string(file), current_user: user, variables: variables)

    expect_graphql_errors_to_be_empty
  end

  def pipeline_nodes
    graphql_data_at(:project, :pipelines, :nodes)
  end

  def pipeline_statuses
    pipeline_nodes.map { |node| node.dig('detailedStatus', 'text') }
  end

  it 'ci/pipelines_list/integration/pipelines_list.html' do
    get project_pipelines_path(project)

    expect(response).to have_gitlab_http_status(:ok)
  end

  it 'ci/pipelines_list/integration/pipelines_list_jenkins.html' do
    jenkins_project.update!(auto_devops_attributes: { enabled: false })

    get project_pipelines_path(jenkins_project)

    expect(response).to have_gitlab_http_status(:ok)
    expect(response.body).to include('data-show-jenkins-ci-prompt="true"')
  end

  describe GraphQL::Query do
    it "#{base_output_path}get_pipelines.query.graphql.json" do
      run_graphql("#{queries_path}get_pipelines.query.graphql", fullPath: project.full_path, first: 15)

      expect(pipeline_statuses).to eq(%w[Failed Running])
    end

    it "#{base_output_path}get_pipelines_empty.query.graphql.json" do
      run_graphql("#{queries_path}get_pipelines.query.graphql", fullPath: jenkins_project.full_path, first: 15)

      expect(pipeline_statuses).to be_empty
    end

    it "#{base_output_path}get_all_pipelines_count.query.graphql.json" do
      run_graphql("#{queries_path}get_all_pipelines_count.query.graphql", fullPath: project.full_path)

      expect(graphql_data_at(:project, :pipelines, :count)).to eq(2)
    end

    it "#{base_output_path}get_all_pipelines_count_empty.query.graphql.json" do
      run_graphql("#{queries_path}get_all_pipelines_count.query.graphql", fullPath: jenkins_project.full_path)

      expect(graphql_data_at(:project, :pipelines, :count)).to eq(0)
    end

    it "#{base_output_path}cancel_pipeline_mutation.mutation.graphql.json", :sidekiq_inline do
      run_graphql("#{mutations_path}cancel_pipeline.mutation.graphql", id: running_pipeline.to_global_id.to_s)

      expect(graphql_data_at(:pipeline_cancel, :errors)).to be_empty
    end

    it "#{base_output_path}retry_pipeline_mutation.mutation.graphql.json", :sidekiq_inline do
      run_graphql("#{mutations_path}retry_pipeline.mutation.graphql", id: failed_pipeline.to_global_id.to_s)

      expect(graphql_data_at(:pipeline_retry, :errors)).to be_empty
    end

    it "#{base_output_path}clear_runner_cache.mutation.graphql.json" do
      run_graphql("#{mutations_path}clear_runner_cache.mutation.graphql",
        input: { projectId: project.to_global_id.to_s })

      expect(graphql_data_at(:runner_cache_clear, :errors)).to be_empty
    end

    it "#{base_output_path}get_pipeline_stage_jobs.query.graphql.json" do
      run_graphql('ci/pipeline_mini_graph/graphql/queries/get_pipeline_stage_jobs.query.graphql',
        id: failed_build.ci_stage.to_global_id.to_s)

      expect(graphql_data_at(:ci_pipeline_stage, :jobs, :nodes).pluck('name')).to eq(%w[failed-job])
    end

    describe 'pipelines with pipeline url details' do
      let_it_be(:merge_request_project, freeze: false) do
        create(:project, :repository, group: group, path: 'pipelines-list-mr-project', developers: user)
      end

      def record_project_pipelines(file, target_project)
        run_graphql(file, fullPath: target_project.full_path, first: 15)
      end

      def create_merge_request_pipelines(source_project)
        detached = create(:merge_request, :with_detached_merge_request_pipeline,
          source_project: source_project, target_project: merge_request_project,
          source_branch: 'markdown', target_branch: 'master')
        merged_results = create(:merge_request, :with_merge_request_pipeline,
          source_project: source_project, target_project: merge_request_project,
          source_branch: 'improve/awesome', target_branch: 'master', merge_sha: merge_request_project.commit.sha)

        [detached, merged_results]
      end

      def expect_merge_request_pipelines(merge_requests)
        web_paths = merge_requests.map do |merge_request|
          project_merge_request_path(merge_request_project, merge_request)
        end

        expect(pipeline_nodes.pluck('mergeRequestEventType')).to contain_exactly('MERGED_RESULT', 'DETACHED')
        expect(pipeline_nodes.map { |node| node.dig('mergeRequest', 'webPath') }).to match_array(web_paths)
      end

      it "#{base_output_path}get_pipelines_merge_requests.query.graphql.json" do
        merge_requests = create_merge_request_pipelines(merge_request_project)

        record_project_pipelines("#{queries_path}get_pipelines.query.graphql", merge_request_project)

        expect_merge_request_pipelines(merge_requests)
      end

      it "#{base_output_path}get_pipelines_fork_merge_requests.query.graphql.json" do
        fork = fork_project(merge_request_project, user, repository: true)
        merge_requests = create_merge_request_pipelines(fork)

        record_project_pipelines("#{queries_path}get_pipelines.query.graphql", fork)

        expect_merge_request_pipelines(merge_requests)
      end

      it "#{base_output_path}get_pipelines_scheduled.query.graphql.json" do
        schedule = create(:ci_pipeline_schedule, project: merge_request_project, owner: user)
        create(:ci_pipeline, project: merge_request_project, pipeline_schedule: schedule)

        record_project_pipelines("#{queries_path}get_pipelines.query.graphql", merge_request_project)

        expect(pipeline_nodes.first['pipelineSchedule']).to include(
          'description' => 'pipeline schedule',
          'editPath' => edit_project_pipeline_schedule_path(merge_request_project, schedule)
        )
      end

      it "#{base_output_path}get_pipelines_invalid_config.query.graphql.json" do
        create(:ci_pipeline, :invalid, project: merge_request_project)

        record_project_pipelines("#{queries_path}get_pipelines.query.graphql", merge_request_project)

        expect(pipeline_nodes.first).to include(
          'yamlErrors' => true,
          'failureReason' => 'The pipeline failed due to an error on the CI/CD configuration file.'
        )
      end
    end

    describe 'pipelines the list refetches after a status update' do
      def record_pipelines(file, pipeline)
        run_graphql(file, fullPath: project.full_path, ids: [pipeline.to_global_id.to_s], first: 1)
      end

      it "#{base_output_path}get_pipelines_after_cancel.query.graphql.json", :sidekiq_inline do
        Ci::CancelPipelineService.new(pipeline: running_pipeline, current_user: user).execute

        record_pipelines("#{queries_path}get_pipelines.query.graphql", running_pipeline)

        expect(pipeline_statuses).to eq(%w[Canceled])
      end

      it "#{base_output_path}get_pipelines_after_graceful_cancel.query.graphql.json", :sidekiq_inline do
        runner_manager = create(:ci_runner_manager, :cancel_gracefully_feature)
        create(:ci_runner_manager_build, build: Ci::Build.find(running_build.id), runner_manager: runner_manager)

        Ci::CancelPipelineService.new(pipeline: running_pipeline, current_user: user).execute

        record_pipelines("#{queries_path}get_pipelines.query.graphql", running_pipeline)

        expect(pipeline_statuses).to eq(%w[Canceling])
      end

      it "#{base_output_path}get_pipelines_after_retry.query.graphql.json", :sidekiq_inline do
        Ci::RetryPipelineService.new(project, user).execute(failed_pipeline)

        record_pipelines("#{queries_path}get_pipelines.query.graphql", failed_pipeline)

        expect(pipeline_statuses).to eq(%w[Running])
      end
    end

    it "#{base_output_path}get_single_pipeline.query.graphql.json" do
      new_pipeline = create(:ci_pipeline, :running, project: project, ref: 'master', sha: project.commit.id)

      run_graphql("#{queries_path}get_single_pipeline.query.graphql",
        fullPath: project.full_path, id: new_pipeline.to_global_id.to_s)

      expect(graphql_data_at(:project, :pipeline, :id)).to eq(new_pipeline.to_global_id.to_s)
    end
  end
end
