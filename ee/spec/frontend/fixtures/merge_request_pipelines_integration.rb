# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Merge request pipelines tab Integration (GraphQL fixtures)', type: :request,
  feature_category: :continuous_integration do
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group, path: 'merge-request-pipelines-group') }
  let_it_be(:project, freeze: false) do
    create(:project, :repository, group: group, path: 'merge-request-pipelines-project', maintainers: user)
  end

  let_it_be(:merge_request, freeze: false) do
    create(:merge_request, source_project: project, target_project: project,
      source_branch: 'feature', target_branch: 'master')
  end

  let_it_be(:pipeline) do
    create(:ci_pipeline, :success, project: project, ref: merge_request.source_branch,
      sha: merge_request.diff_head_sha, head_pipeline_of: merge_request)
  end

  let_it_be(:test_stage) { create(:ci_stage, pipeline: pipeline, name: 'test', position: 0, status: 'success') }
  let_it_be(:deploy_stage) { create(:ci_stage, pipeline: pipeline, name: 'deploy', position: 1, status: 'manual') }
  let_it_be(:job) { create(:ci_build, :success, name: 'job2', ci_stage: test_stage, pipeline: pipeline) }
  let_it_be(:manual_job) { create(:ci_build, :manual, name: 'job1', ci_stage: deploy_stage, pipeline: pipeline) }
  let_it_be(:downstream_pipelines) { create_list(:ci_pipeline, 4, :success, child_of: pipeline) }

  let_it_be(:merged_result_merge_request) do
    create(:merge_request, source_project: project, target_project: project,
      source_branch: 'markdown', target_branch: 'master')
  end

  let_it_be(:merged_result_pipeline) do
    create(:ci_pipeline, :merged_result_pipeline, :success, merge_request: merged_result_merge_request,
      sha: project.commit.sha)
  end

  let_it_be(:merged_result_stage) do
    create(:ci_stage, pipeline: merged_result_pipeline, name: 'test', position: 0, status: 'success')
  end

  let_it_be(:merged_result_job) do
    create(:ci_build, :success, name: 'test', ci_stage: merged_result_stage, pipeline: merged_result_pipeline)
  end

  let_it_be(:empty_merge_request) do
    create(:merge_request, source_project: project, target_project: project,
      source_branch: 'fix', target_branch: 'master')
  end

  let_it_be(:running_merge_request, freeze: false) do
    create(:merge_request, source_project: project, target_project: project,
      source_branch: 'improve/awesome', target_branch: 'master')
  end

  let_it_be_with_reload(:running_pipeline) do
    create(:ci_pipeline, :detached_merge_request_pipeline, :running, merge_request: running_merge_request,
      head_pipeline_of: running_merge_request)
  end

  let_it_be_with_reload(:build_stage) do
    create(:ci_stage, pipeline: running_pipeline, name: 'build', position: 0, status: 'running')
  end

  let_it_be_with_reload(:running_test_stage) do
    create(:ci_stage, pipeline: running_pipeline, name: 'test', position: 1, status: 'created')
  end

  let_it_be_with_reload(:build_job) do
    create(:ci_build, :running, name: 'compile', ci_stage: build_stage, pipeline: running_pipeline)
  end

  let_it_be_with_reload(:test_job) do
    create(:ci_build, :created, name: 'rspec', ci_stage: running_test_stage, pipeline: running_pipeline)
  end

  let_it_be_with_reload(:running_downstream) { create(:ci_pipeline, :running, child_of: running_pipeline) }

  base_output_path = 'graphql/ci/merge_request_pipelines/integration/'
  page_output_path = 'ci/merge_request_pipelines/integration/'

  before do
    sign_in(user)
  end

  def run_graphql(file, variables)
    query = get_graphql_query_as_string("ci/merge_requests/graphql/queries/#{file}")
    post_graphql(query, current_user: user, variables: variables)

    expect_graphql_errors_to_be_empty
  end

  def run_mr_graphql(file, mr, variables = {})
    run_graphql(file, { fullPath: project.full_path, mergeRequestIid: mr.iid.to_s }.merge(variables))
  end

  def pipeline_nodes
    graphql_data_at(:project, :merge_request, :pipelines, :nodes)
  end

  describe 'page data' do
    {
      'page' => :merge_request,
      'page_merged_result' => :merged_result_merge_request,
      'page_empty' => :empty_merge_request,
      'page_running' => :running_merge_request
    }.each do |fixture_name, merge_request_name|
      context "for #{merge_request_name}" do
        let(:page_merge_request) { public_send(merge_request_name) }

        it "#{page_output_path}#{fixture_name}.html" do
          get project_merge_request_path(project, page_merge_request)

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include('id="commit-pipeline-table-view"')
        end

        it "#{page_output_path}#{fixture_name}_widget.json" do
          get project_merge_request_path(project, page_merge_request, format: :json, serializer: 'widget')

          expect(json_response).to include(
            'iid' => page_merge_request.iid,
            'merge_request_path' => project_merge_request_path(project, page_merge_request),
            'can_create_pipeline_in_target_project' => true,
            'source_project_full_path' => project.full_path,
            'target_project_full_path' => project.full_path
          )
        end
      end
    end
  end

  describe 'merge request with a branch pipeline' do
    it "#{base_output_path}get_merge_request_pipelines.query.graphql.json" do
      run_mr_graphql('get_merge_request_pipelines.query.graphql', merge_request, first: 15)

      expect(pipeline_nodes).to contain_exactly(a_hash_including(
        'id' => pipeline.to_global_id.to_s,
        'detailedStatus' => a_hash_including('text' => 'Passed'),
        'mergeRequestEventType' => nil,
        'hasManualActions' => true
      ))
      expect(pipeline_nodes.first.dig('stages', 'nodes').map { |stage| stage.dig('detailedStatus', 'text') })
        .to eq(%w[Passed Manual])
    end

    it "#{base_output_path}get_pipelines_downstream.query.graphql.json" do
      run_mr_graphql('get_pipelines_downstream.query.graphql', merge_request, ids: [pipeline.to_global_id.to_s])

      expect(pipeline_nodes.first['downstream']).to include('count' => 4, 'nodes' => have_attributes(size: 3))
    end

    it "#{base_output_path}get_pipeline_creation_requests.query.graphql.json" do
      run_mr_graphql('get_pipeline_creation_requests.query.graphql', merge_request)

      expect(graphql_data_at(:project, :merge_request, :pipeline_creation_requests)).to eq([])
    end
  end

  describe 'merge request with a merged results pipeline' do
    it "#{base_output_path}get_merge_request_pipelines_merged_result.query.graphql.json" do
      run_mr_graphql('get_merge_request_pipelines.query.graphql', merged_result_merge_request, first: 15)

      expect(pipeline_nodes).to contain_exactly(a_hash_including(
        'detailedStatus' => a_hash_including('text' => 'Passed'),
        'mergeRequestEventType' => 'MERGED_RESULT'
      ))
    end
  end

  describe 'merge request without pipelines' do
    it "#{base_output_path}get_merge_request_pipelines_empty.query.graphql.json" do
      run_mr_graphql('get_merge_request_pipelines.query.graphql', empty_merge_request, first: 15)

      expect(graphql_data_at(:project, :merge_request, :pipelines)).to include('count' => 0, 'nodes' => [])
    end
  end

  describe 'merge request with a running merge request pipeline' do
    def record_single_pipeline
      run_graphql('get_merge_request_single_pipeline.query.graphql',
        { fullPath: project.full_path, id: running_pipeline.to_global_id.to_s })

      graphql_data_at(:project, :pipeline)
    end

    def record_downstream
      run_mr_graphql('get_pipelines_downstream.query.graphql', running_merge_request,
        ids: [running_pipeline.to_global_id.to_s])

      pipeline_nodes.first.dig('downstream', 'nodes')
    end

    def record_creation_requests
      run_mr_graphql('get_pipeline_creation_requests.query.graphql', running_merge_request)

      graphql_data_at(:project, :merge_request, :pipeline_creation_requests)
    end

    def stage_statuses(pipeline_data)
      pipeline_data.dig('stages', 'nodes').map { |stage| stage.dig('detailedStatus', 'text') }
    end

    it "#{base_output_path}get_merge_request_pipelines_running.query.graphql.json" do
      run_mr_graphql('get_merge_request_pipelines.query.graphql', running_merge_request, first: 15)

      expect(pipeline_nodes).to contain_exactly(a_hash_including(
        'id' => running_pipeline.to_global_id.to_s,
        'detailedStatus' => a_hash_including('text' => 'Running'),
        'mergeRequestEventType' => 'DETACHED'
      ))
      expect(stage_statuses(pipeline_nodes.first)).to eq(%w[Running Created])
    end

    it "#{base_output_path}get_pipelines_downstream_running.query.graphql.json" do
      expect(record_downstream).to contain_exactly(a_hash_including(
        'id' => running_downstream.to_global_id.to_s,
        'detailedStatus' => a_hash_including('text' => 'Running')
      ))
    end

    it "#{base_output_path}get_pipeline_creation_requests_running.query.graphql.json" do
      expect(record_creation_requests).to eq([])
    end

    context 'when the build stage passes' do
      before do
        build_job.update!(status: :success)
        build_stage.update!(status: :success)
        test_job.update!(status: :pending)
        running_test_stage.update!(status: :pending)
      end

      it "#{base_output_path}get_merge_request_single_pipeline_build_passed.query.graphql.json" do
        pipeline_data = record_single_pipeline

        expect(pipeline_data['detailedStatus']).to include('text' => 'Running')
        expect(stage_statuses(pipeline_data)).to eq(%w[Passed Pending])
      end
    end

    context 'when the pipeline passes' do
      before do
        [build_job, test_job, build_stage, running_test_stage, running_pipeline].each do |record|
          record.update!(status: :success)
        end
      end

      it "#{base_output_path}get_merge_request_single_pipeline_passed.query.graphql.json" do
        pipeline_data = record_single_pipeline

        expect(pipeline_data['detailedStatus']).to include('text' => 'Passed')
        expect(stage_statuses(pipeline_data)).to eq(%w[Passed Passed])
      end
    end

    context 'when the downstream pipeline passes' do
      before do
        running_downstream.update!(status: :success)
      end

      it "#{base_output_path}get_pipelines_downstream_passed.query.graphql.json" do
        expect(record_downstream).to contain_exactly(a_hash_including(
          'detailedStatus' => a_hash_including('text' => 'Passed')
        ))
      end
    end

    context 'with pipeline creation requests', :clean_gitlab_redis_shared_state do
      let(:requests) { Ci::PipelineCreation::Requests }

      it "#{base_output_path}get_pipeline_creation_requests_succeeded.query.graphql.json" do
        new_pipeline = create(:ci_pipeline, :detached_merge_request_pipeline, :created,
          merge_request: running_merge_request)
        requests.succeeded(requests.start_for_merge_request(running_merge_request, user_initiated: true),
          new_pipeline.id)

        expect(record_creation_requests).to contain_exactly(a_hash_including(
          'status' => 'SUCCEEDED',
          'pipeline' => a_hash_including('id' => new_pipeline.to_global_id.to_s)
        ))
      end

      it "#{base_output_path}get_pipeline_creation_requests_failed_user_initiated.query.graphql.json" do
        requests.failed(requests.start_for_merge_request(running_merge_request, user_initiated: true),
          'No stages / jobs for this pipeline.')

        expect(record_creation_requests).to contain_exactly(a_hash_including(
          'status' => 'FAILED',
          'userInitiated' => true
        ))
      end
    end
  end
end
