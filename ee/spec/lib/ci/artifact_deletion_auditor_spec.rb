# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::ArtifactDeletionAuditor, :request_store, feature_category: :job_artifacts do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:job) { create(:ci_build, name: 'build-job', pipeline: pipeline, project: project) }

  let(:artifact) { create(:ci_job_artifact, :archive, job: job, project: project) }

  subject(:execute) { described_class.new(artifacts: artifacts, current_user: current_user).execute }

  describe '#execute' do
    let(:artifacts) { [artifact] }
    let(:current_user) { user }

    before do
      stub_licensed_features(admin_audit_log: true, audit_events: true, extended_audit_events: true)
    end

    it 'audits the deletion with the artifact, job and pipeline details' do
      expect { execute }.to change { AuditEventReader.count }.by(1)

      expect(AuditEventReader.last.details).to include(
        event_name: 'job_artifact_deleted',
        custom_message: "Deleted job artifact archive (ci_build_artifacts.zip) from job build-job (##{job.id})",
        artifact_id: artifact.id,
        artifact_type: 'archive',
        filename: 'ci_build_artifacts.zip',
        job_id: job.id,
        job_name: 'build-job',
        Labkit::Fields::GL_PIPELINE_ID.to_sym => pipeline.id,
        expire_at: 'never'
      )
      expect(AuditEventReader.last).to have_attributes(
        author_id: user.id, project_id: project.id, target_id: job.id, target_type: 'Ci::Build'
      )
    end

    context 'when the user acts through a composite identity' do
      let_it_be(:service_account) { create(:user, :ai_service_account) }

      before do
        ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, user, context: :authentication)
      end

      it 'attributes the event to the service account and records the human author', :aggregate_failures do
        execute

        event = AuditEventReader.last
        expect(event).to have_attributes(author_id: service_account.id, target_id: job.id)
        expect(event.details).to include(
          event_name: 'job_artifact_deleted',
          human_author_id: user.id,
          human_author_name: user.name,
          human_author_username: user.username
        )
      end
    end

    context 'with an expiry date', time_travel_to: Time.zone.parse('2026-11-25 00:00:00 UTC') do
      let(:artifact) { create(:ci_job_artifact, :archive, job: job, project: project, expire_at: 1.day.from_now) }

      it 'records the expiry date' do
        execute

        expect(AuditEventReader.last.details).to include(expire_at: '2026-11-26T00:00:00Z')
      end
    end

    context 'with several artifacts' do
      let(:metadata) { create(:ci_job_artifact, :metadata, job: job, project: project) }
      let(:artifacts) { [artifact, metadata] }

      it 'audits each artifact through a single auditor call' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).once.and_call_original

        expect { execute }.to change { AuditEventReader.count }.by(2)
        expect(AuditEventReader.last(2).map { |event| event.details[:artifact_id] })
          .to contain_exactly(artifact.id, metadata.id)
      end
    end

    context 'without a current user' do
      let(:current_user) { nil }

      it 'does not audit' do
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        execute
      end
    end

    context 'without artifacts' do
      let(:artifacts) { [] }

      it 'does not audit' do
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        execute
      end
    end
  end
end
