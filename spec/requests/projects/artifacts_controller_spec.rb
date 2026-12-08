# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Projects artifacts controller', feature_category: :job_artifacts do
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:job) { create(:ci_build, :artifacts, pipeline: pipeline) }

  describe 'GET file' do
    context 'with a GeoJSON artifact' do
      let(:path) { 'maps/map.geojson' }
      let(:entry) { Gitlab::Ci::Build::Artifacts::Metadata::Entry.new(path, { path => { size: 42 } }) }

      before do
        allow_next_found_instance_of(Ci::Build) do |build|
          allow(build).to receive(:artifacts_metadata_entry).with(path).and_return(entry)
        end
      end

      it 'shows the stored-as-artifact error instead of the artifact placeholder', :aggregate_failures do
        get file_project_job_artifacts_path(project, job, path)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to have_css('.blob-viewer[data-type="rich"]', text: 'it is stored as a job artifact')
        expect(response.body).not_to include("Build artifact #{path}")
      end
    end
  end
end
