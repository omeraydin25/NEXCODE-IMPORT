# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::PipelinesController, feature_category: :continuous_integration do
  let_it_be(:project) { create(:project, :small_repo) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:build_stage) { create(:ci_stage, pipeline: pipeline, name: 'build') }

  before_all do
    create(:ci_build, pipeline: pipeline, ci_stage: build_stage)
    create(:ci_bridge, pipeline: pipeline, ci_stage: build_stage)
    create(:generic_commit_status, pipeline: pipeline, ci_stage: build_stage)
  end

  before do
    login_as(user)
  end

  describe 'GET index.html' do
    subject(:request_index) do
      get namespace_project_pipelines_path(namespace_id: project.namespace, project_id: project, format: :html)
    end

    it_behaves_like 'pushed feature flag', :pipeline_name_filter

    context 'when the flag is enabled for another project' do
      let_it_be(:other_project) { create(:project) }

      before do
        stub_feature_flags(pipeline_name_filter: other_project)
      end

      it 'pushes the flag as disabled for this project' do
        request_index

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_pushed_frontend_feature_flags(pipelineNameFilter: false)
      end
    end
  end

  describe 'GET index.json' do
    it 'returns not found' do
      get namespace_project_pipelines_path(namespace_id: project.namespace, project_id: project, format: :json)

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe 'GET status.json' do
    it 'returns not found' do
      get "#{project_pipeline_path(project, pipeline)}/status.json"

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe "GET stages.json" do
    it 'does not execute N+1 queries' do
      # A failed job renders a troubleshooting link through `help_page_path`,
      # which resolves the organization data context once per request. Keep one
      # in the control so the comparison measures per-job queries only.
      create(:ci_build, pipeline: pipeline, ci_stage: build_stage, status: :failed)

      request_build_stage

      control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
        request_build_stage
      end

      create(:ci_build, pipeline: pipeline, ci_stage: build_stage)

      2.times do |i|
        create(:ci_build,
          name: "test retryable #{i}",
          pipeline: pipeline,
          ci_stage: build_stage,
          status: :failed)
      end

      expect { request_build_stage }.not_to exceed_all_query_limit(control)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'does not set Last-Modified' do
      create(:ci_build, :retried, :failed, pipeline: pipeline, ci_stage: build_stage)

      request_build_stage

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.headers['Last-Modified']).to be_nil
      expect(response.headers['Cache-Control']).to eq('max-age=0, private, must-revalidate')
    end

    context 'with retried builds' do
      it 'does not execute N+1 queries' do
        create(:ci_build, :retried, :failed, pipeline: pipeline, ci_stage: build_stage)

        request_build_stage(retried: true)

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
          request_build_stage(retried: true)
        end

        create(:ci_build, :retried, :failed, pipeline: pipeline, ci_stage: build_stage)
        create(:ci_build, :failed, pipeline: pipeline, ci_stage: build_stage)

        expect { request_build_stage(retried: true) }.not_to exceed_all_query_limit(control)

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'returns retried builds in the correct order' do
        create(:ci_build, :retried, :failed, pipeline: pipeline, ci_stage: build_stage, name: 'retried_job_1')
        create(:ci_build, :retried, :success, pipeline: pipeline, ci_stage: build_stage, name: 'retried_job_2')
        create(:ci_build, :retried, :running, pipeline: pipeline, ci_stage: build_stage, name: 'retried_job_3')
        create(:ci_build, :retried, :canceled, pipeline: pipeline, ci_stage: build_stage, name: 'retried_job_4')
        create(:ci_build, :retried, :pending, pipeline: pipeline, ci_stage: build_stage, name: 'retried_job_5')

        request_build_stage(retried: true)

        expect(response).to have_gitlab_http_status(:ok)

        retried_jobs = json_response['retried']
        job_names = retried_jobs.pluck('name')
        expected_order = %w[retried_job_1 retried_job_5 retried_job_3 retried_job_4 retried_job_2]

        expect(job_names).to eq(expected_order)
      end
    end

    def request_build_stage(params = {})
      get stage_namespace_project_pipeline_path(
        params.merge(
          namespace_id: project.namespace.to_param,
          project_id: project.to_param,
          id: pipeline.id,
          stage: 'build',
          format: :json
        )
      )
    end
  end
end
