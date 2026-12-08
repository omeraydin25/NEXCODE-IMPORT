# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CleanupSessionCapsulesWorker, :clean_gitlab_redis_shared_state,
  feature_category: :duo_agent_platform do
  let_it_be(:workflow) { create(:duo_workflows_workflow) }

  let(:worker) { described_class.new }

  it_behaves_like 'an idempotent worker' do
    before do
      create(:duo_workflows_session_capsule, :expired, workflow: workflow)
    end
  end

  describe '#perform' do
    subject(:perform) { worker.perform }

    let!(:active_capsule) { create(:duo_workflows_session_capsule, workflow: workflow) }
    let!(:expired_capsule) { create(:duo_workflows_session_capsule, :expired, workflow: workflow) }
    let!(:pending_capsule) do
      create(:duo_workflows_session_capsule, workflow: workflow, status: :pending_destruction)
    end

    it 'destroys expired and pending_destruction capsules with their files' do
      removed_paths = [expired_capsule, pending_capsule].map { |capsule| capsule.file.path }

      perform

      expect(Ai::DuoWorkflows::SessionCapsule.all).to contain_exactly(active_capsule)
      expect(removed_paths.select { |path| File.exist?(path) }).to be_empty
      expect(File.exist?(active_capsule.file.path)).to be(true)
    end

    it 'logs what it did' do
      expect(worker).to receive(:log_extra_metadata_on_done).with(:marked_count, 1)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:destroyed_count, 2)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:failed_count, 0)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:resumed_after_id, nil)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:stopped_after_id, nil)

      perform
    end

    context 'when the file is in object storage' do
      let(:object_store) { Gitlab.config.duo_session_capsules.object_store }
      let!(:fog) do
        stub_object_storage_uploader(config: object_store, uploader: Ai::DuoWorkflows::SessionCapsuleUploader)
      end

      let!(:remote_capsule) do
        create(:duo_workflows_session_capsule, workflow: workflow, status: :pending_destruction)
      end

      it 'removes the stored file' do
        expect(remote_capsule.file_store).to eq(ObjectStorage::Store::REMOTE)
        key = remote_capsule.file.path
        stored_file = -> { fog.directories.new(key: object_store.remote_directory).files.head(key) }
        expect(stored_file.call).to be_present

        perform

        expect(Ai::DuoWorkflows::SessionCapsule.exists?(remote_capsule.id)).to be(false)
        expect(stored_file.call).to be_nil
      end
    end

    context 'when the file is already gone' do
      before do
        File.delete(pending_capsule.file.path)
      end

      it 'destroys the row' do
        perform

        expect(Ai::DuoWorkflows::SessionCapsule.exists?(pending_capsule.id)).to be(false)
      end
    end

    context 'when removing a file fails' do
      let(:error) { StandardError.new('storage unavailable') }
      let(:failing_capsule_ids) { [] }

      before do
        # The stub applies to every new uploader, so only the first one fails.
        allow_next_instance_of(Ai::DuoWorkflows::SessionCapsuleUploader) do |uploader|
          next if failing_capsule_ids.any?

          failing_capsule_ids << uploader.model.id
          allow(uploader).to receive(:remove!).and_raise(error)
        end
      end

      it 'keeps the row pending_destruction for the next run and destroys the rest' do
        allow(Gitlab::ErrorTracking).to receive(:track_exception)

        perform

        failing_capsule = Ai::DuoWorkflows::SessionCapsule.find(failing_capsule_ids.sole)
        expect(Gitlab::ErrorTracking).to have_received(:track_exception)
          .with(error, session_capsule_id: failing_capsule.id).once
        expect(failing_capsule).to be_pending_destruction
        expect(File.exist?(failing_capsule.file.path)).to be(true)
        expect(Ai::DuoWorkflows::SessionCapsule.all).to contain_exactly(active_capsule, failing_capsule)
      end
    end

    context 'when older capsules keep failing to be removed' do
      let!(:newer_capsule) do
        create(:duo_workflows_session_capsule, workflow: workflow, status: :pending_destruction)
      end

      let(:failed_ids) { [] }

      before do
        stub_const("#{described_class}::BATCH_SIZE", 1)
        stub_const("#{described_class}::MAX_RUNTIME", 0)
        allow(Gitlab::ErrorTracking).to receive(:track_exception) do |_exception, extra|
          failed_ids << extra[:session_capsule_id]
        end

        allow_next_instance_of(Ai::DuoWorkflows::SessionCapsuleUploader) do |uploader|
          allow(uploader).to receive(:remove!).and_raise(StandardError) unless uploader.model == newer_capsule
        end
      end

      it 'reaches newer capsules in later runs instead of retrying the failing ones first' do
        3.times { described_class.new.perform }

        expect(failed_ids).to eq([expired_capsule.id, pending_capsule.id])
        expect(Ai::DuoWorkflows::SessionCapsule.exists?(newer_capsule.id)).to be(false)
      end

      it 'resumes after the last capsule when a run stops in the middle of a batch' do
        stub_const("#{described_class}::BATCH_SIZE", 2)

        described_class.new.perform

        expect(failed_ids).to eq([expired_capsule.id])

        2.times { described_class.new.perform }

        expect(failed_ids).to eq([expired_capsule.id, pending_capsule.id])
        expect(Ai::DuoWorkflows::SessionCapsule.exists?(newer_capsule.id)).to be(false)
      end

      it 'starts again from the oldest capsule after a full pass' do
        4.times { described_class.new.perform }

        expect(failed_ids).to eq([expired_capsule.id, pending_capsule.id])

        described_class.new.perform

        expect(failed_ids.last).to eq(expired_capsule.id)
      end

      it 'logs where each run resumed and stopped' do
        next_worker = described_class.new
        [worker, next_worker].each { |w| allow(w).to receive(:log_extra_metadata_on_done) }

        worker.perform
        next_worker.perform

        expect(worker).to have_received(:log_extra_metadata_on_done).with(:resumed_after_id, nil)
        expect(worker).to have_received(:log_extra_metadata_on_done).with(:stopped_after_id, expired_capsule.id)
        expect(next_worker).to have_received(:log_extra_metadata_on_done)
          .with(:resumed_after_id, expired_capsule.id)
        expect(next_worker).to have_received(:log_extra_metadata_on_done).with(:stopped_after_id, pending_capsule.id)
      end
    end

    context 'when the batch size is smaller than the work' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 1)
        create(:duo_workflows_session_capsule, :expired, workflow: workflow)
      end

      it 'keeps going until everything is cleaned up' do
        perform

        expect(Ai::DuoWorkflows::SessionCapsule.all).to contain_exactly(active_capsule)
      end

      context 'when the run is over time' do
        before do
          allow_next_instance_of(Gitlab::Metrics::RuntimeLimiter) do |limiter|
            allow(limiter).to receive(:over_time?).and_return(true)
          end
        end

        it 'stops after one batch of each step' do
          perform

          expect(Ai::DuoWorkflows::SessionCapsule.count).to eq(3)
          expect(Ai::DuoWorkflows::SessionCapsule.pending_destruction.count).to eq(1)
        end
      end
    end
  end
end
