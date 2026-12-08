# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::BuildArtifactsController, feature_category: :job_artifacts do
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:ci_build) { create(:ci_build, :artifacts, project: project) }

  describe '#download' do
    it 'redirects' do
      get download_project_build_artifacts_path(project, ci_build, query_parameter: 1)

      expect(response).to redirect_to download_project_job_artifacts_path(project, ci_build, query_parameter: 1)
    end
  end

  describe '#browse' do
    it 'redirects' do
      get browse_project_build_artifacts_path(project, ci_build, path: 'test')

      expect(response).to redirect_to browse_project_job_artifacts_path(project, ci_build, path: 'test')
    end

    # No ref is given, so this also covers the early return in `job_from_ref`.
    context 'when the build does not exist' do
      it 'returns not found' do
        get browse_project_build_artifacts_path(project, non_existing_record_id, path: 'test')

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe '#latest_succeeded' do
    let_it_be(:pipeline) { create(:ci_pipeline, :success, project: project) }
    let_it_be(:latest_build) { create(:ci_build, :success, :artifacts, pipeline: pipeline, name: 'rspec') }

    # The legacy route has no named helper, because the `-/jobs` route has its name.
    it 'redirects' do
      get "/#{project.full_path}/builds/artifacts/#{pipeline.ref}", params: { job: 'rspec' }

      expect(response).to redirect_to latest_succeeded_project_artifacts_path(
        project, latest_build, ref_name_and_path: pipeline.ref, job: 'rspec'
      )
    end
  end

  describe '#file' do
    it 'redirects' do
      get file_project_build_artifacts_path(project, ci_build, path: 'test')

      expect(response).to redirect_to file_project_job_artifacts_path(project, ci_build, path: 'test')
    end
  end

  describe '#raw' do
    it 'redirects' do
      get raw_project_build_artifacts_path(project, ci_build, path: 'test')

      expect(response).to redirect_to raw_project_job_artifacts_path(project, ci_build, path: 'test')
    end
  end
end
