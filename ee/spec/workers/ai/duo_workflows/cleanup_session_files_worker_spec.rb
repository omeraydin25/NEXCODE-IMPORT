# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CleanupSessionFilesWorker, feature_category: :duo_agent_platform do
  subject(:worker) { described_class.new }

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  let!(:active) { create_session_file }
  let!(:deleted_through_rails) { create_session_file.tap { |file| file.workflow.destroy! } }
  let!(:deleted_through_sql) { create_session_file.tap { |file| file.workflow.delete } }
  let!(:archived) do
    create_session_file(created_at: (Ai::DuoWorkflows::CHECKPOINT_RETENTION_DAYS + 1).days.ago)
  end

  # @note The workflows share one project and one user, which the worker never reads.
  def create_session_file(**workflow_attributes)
    workflow = create(:duo_workflows_workflow, project: project, user: user, **workflow_attributes)

    create(:duo_workflows_session_file, workflow: workflow)
  end

  it_behaves_like 'an idempotent worker'

  it 'defers on database health signals for the duo_workflows_session_files table' do
    expect(described_class.database_health_check_attrs).to include(
      gitlab_schema: :gitlab_main_org, tables: [:duo_workflows_session_files], delay_by: 1.minute)
  end

  describe '#perform' do
    it 'destroys files of deleted and archived workflows and keeps the rest' do
      worker.perform

      expect(Ai::DuoWorkflows::SessionFile.all).to contain_exactly(active)
    end

    it 'removes the stored files' do
      paths = [deleted_through_rails, deleted_through_sql, archived].map { |file| file.file.path }

      worker.perform

      expect(paths).to all(satisfy { |path| !File.exist?(path) })
      expect(File.exist?(active.file.path)).to be(true)
    end

    it 'logs how many files were destroyed' do
      expect(worker).to receive(:log_extra_metadata_on_done).with(:destroyed_count, 3)
      expect(worker).to receive(:log_extra_metadata_on_done).with(:over_time, false)

      worker.perform
    end

    context 'when a file fails to be destroyed' do
      before do
        # The id is only loaded after allocation, so it is checked when destroy! is called.
        allow_next_found_instance_of(Ai::DuoWorkflows::SessionFile) do |session_file|
          allow(session_file).to receive(:destroy!).and_wrap_original do |original|
            raise ActiveRecord::RecordNotDestroyed if session_file.id == deleted_through_sql.id

            original.call
          end
        end
      end

      it 'tracks the error, keeps the file and destroys the others' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(instance_of(ActiveRecord::RecordNotDestroyed), session_file_id: deleted_through_sql.id)

        worker.perform

        expect(Ai::DuoWorkflows::SessionFile.all).to contain_exactly(active, deleted_through_sql)
      end
    end

    context 'when a stored file cannot be removed' do
      before do
        allow_next_instance_of(Ai::DuoWorkflows::SessionFileUploader) do |uploader|
          allow(uploader).to receive(:remove!).and_raise(Excon::Error::Timeout)
        end
      end

      it 'keeps the rows so the files are retried on the next run' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(instance_of(Excon::Error::Timeout), session_file_id: anything).exactly(3).times

        expect { worker.perform }.not_to change { Ai::DuoWorkflows::SessionFile.count }
      end
    end

    context 'when the stored file is already gone' do
      it 'still destroys the row' do
        deleted_through_sql.file.remove!

        worker.perform

        expect(Ai::DuoWorkflows::SessionFile.exists?(deleted_through_sql.id)).to be(false)
      end
    end

    context 'when the runtime limit is reached' do
      before do
        # The first batch holds the lowest id, so it must be a file to destroy.
        active.destroy!
        stub_const("#{described_class}::BATCH_SIZE", 1)
        allow_next_instance_of(Gitlab::Metrics::RuntimeLimiter) do |limiter|
          allow(limiter).to receive_messages(over_time?: true, was_over_time?: true)
        end
      end

      it 'stops after the first batch' do
        expect { worker.perform }.to change { Ai::DuoWorkflows::SessionFile.count }.by(-1)
      end
    end
  end
end
