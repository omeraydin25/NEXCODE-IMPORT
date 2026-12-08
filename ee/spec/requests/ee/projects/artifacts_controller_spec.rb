# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::ArtifactsController, feature_category: :job_artifacts do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { project.first_owner }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }

  let(:job) { create(:ci_build, :success, :artifacts, pipeline: pipeline) }
  let!(:artifact) { job.job_artifacts.erasable.first }

  before do
    stub_licensed_features(audit_events: true)
    sign_in(user)
  end

  describe 'DELETE /:namespace/:project/-/artifacts/:id' do
    subject(:destroy_artifact) { delete project_artifact_path(project, artifact) }

    it 'records a job_artifact_deleted audit event' do
      expect { destroy_artifact }.to change { AuditEventReader.count }.by(1)

      expect(AuditEventReader.last.details).to include(
        event_name: 'job_artifact_deleted',
        artifact_id: artifact.id,
        job_id: job.id
      )
    end

    context 'when the artifact cannot be deleted' do
      before do
        allow_next_found_instance_of(Ci::JobArtifact) do |instance|
          allow(instance).to receive(:destroy).and_return(false)
        end
      end

      it 'does not record an audit event' do
        expect { destroy_artifact }.not_to change { AuditEventReader.count }
      end
    end
  end
end
