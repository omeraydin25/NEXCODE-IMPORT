# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::JobArtifacts::DestroyBatchService, feature_category: :job_artifacts do
  include EE::GeoHelpers

  describe '.execute' do
    subject(:result) { service.execute }

    let(:service) { described_class.new(Ci::JobArtifact.all, pick_up_at: Time.current) }

    let_it_be(:artifact) { create(:ci_job_artifact, :zip) }
    let_it_be(:event_data) { { job_ids: [artifact.job_id] } }

    it 'destroys all expired artifacts', :sidekiq_inline do
      expect { result }.to change { Ci::JobArtifact.count }.by(-1)
    end

    it 'publishes Ci::JobArtifactsDeletedEvent' do
      expect { result }.to publish_event(Ci::JobArtifactsDeletedEvent).with(event_data)
    end

    context 'when a current user is given' do
      let_it_be(:user) { create(:user) }

      let(:service) { described_class.new(Ci::JobArtifact.all, pick_up_at: Time.current, current_user: user) }

      it 'audits the deleted artifacts' do
        expect_next_instance_of(Ci::ArtifactDeletionAuditor, artifacts: [artifact], current_user: user) do |auditor|
          expect(auditor).to receive(:execute)
        end

        result
      end
    end

    context 'when no current user is given' do
      it 'does not audit, because the deletion is automatic' do
        expect(Ci::ArtifactDeletionAuditor).not_to receive(:new)

        result
      end
    end

    context 'when jobs_destroyed is true' do
      let(:service) do
        described_class.new(Ci::JobArtifact.all, pick_up_at: Time.current, jobs_destroyed: true)
      end

      it 'does not publish Ci::JobArtifactsDeletedEvent' do
        expect { result }.not_to publish_event(Ci::JobArtifactsDeletedEvent)
      end

      it 'still destroys the artifacts' do
        expect { result }.to change { Ci::JobArtifact.count }.by(-1)
      end
    end

    context 'with Geo replication' do
      let_it_be(:primary) { create(:geo_node, :primary) }
      let_it_be(:secondary) { create(:geo_node) }

      before do
        stub_current_geo_node(primary)
        Gitlab::ExclusiveLease.skipping_transaction_check { create(:ee_ci_job_artifact, :archive) }
      end

      it 'creates an Geo::EventLog', :sidekiq_inline do
        expect { result }.to change { ::Geo::Event.count }.by(2)
      end

      context 'JobArtifact batch destroy fails' do
        before do
          expect(Ci::DeletedObject)
            .to receive(:bulk_import)
            .once
            .and_raise(ActiveRecord::RecordInvalid)
        end

        it 'does not create a JobArtifactDeletedEvent' do
          expect { result }.to raise_error(ActiveRecord::RecordInvalid)
                            .and not_change { Ci::JobArtifact.count }
        end
      end
    end
  end
end
