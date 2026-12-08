# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::SyncWorker, :aggregate_failures, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:user) { create(:user) }

  let(:oldrev) { 'oldrev' }
  let(:newrev) { 'newrev' }
  let(:ref) { "refs/heads/#{project.default_branch}" }
  let(:path) { Gitlab::Ai::DapFactory::Configuration::PATH }

  subject(:perform) { described_class.new.perform(project.id, user.id, oldrev, newrev, ref) }

  # So that stubbing `project.repository` reaches the instance the worker loads.
  before do
    stub_licensed_features(ai_catalog: true)
    allow(Project).to receive(:find_by_id).and_call_original
    allow(Project).to receive(:find_by_id).with(project.id).and_return(project)
  end

  # The worker compares the file's blob at both commits; a commit with no blob means no file there.
  def stub_blobs(old_id:, new_id:)
    blobs = [[oldrev, old_id], [newrev, new_id]].filter_map do |commit_id, blob_id|
      instance_double(Gitlab::Git::Blob, commit_id: commit_id, id: blob_id) if blob_id
    end

    allow(project.repository).to receive(:blobs_at)
      .with([[oldrev, path], [newrev, path]], blob_size_limit: 0).and_return(blobs)
  end

  def expect_publish(result: ServiceResponse.success)
    expect(Ai::Catalog::SoftwareFactories::PublishService).to receive(:new)
      .with(project: project, current_user: user, newrev: newrev).once
      .and_return(instance_double(Ai::Catalog::SoftwareFactories::PublishService, execute: result))
    expect(Ai::DapFactory::SyncService).not_to receive(:new)
  end

  def expect_no_publish
    expect(Ai::Catalog::SoftwareFactories::PublishService).not_to receive(:new)
    expect(Ai::DapFactory::SyncService).not_to receive(:new)
  end

  describe '#perform' do
    it 'publishes when the file changed in the push' do
      stub_blobs(old_id: 'blob-before', new_id: 'blob-after')
      expect_publish

      perform
    end

    it 'publishes when the push added the file' do
      stub_blobs(old_id: nil, new_id: 'blob-after')
      expect_publish

      perform
    end

    it 'publishes when the push removed the file' do
      stub_blobs(old_id: 'blob-before', new_id: nil)
      expect_publish

      perform
    end

    context 'when the push creates the branch' do
      def stub_new_branch(blob_id:)
        blobs = [instance_double(Gitlab::Git::Blob, commit_id: newrev, id: blob_id)].select(&:id)

        allow(project.repository).to receive(:blobs_at)
          .with([[newrev, path]], blob_size_limit: 0).and_return(blobs)
      end

      it 'publishes when the branch has the file' do
        stub_new_branch(blob_id: 'blob-after')
        expect_publish

        described_class.new.perform(project.id, user.id, Gitlab::Git::SHA1_BLANK_SHA, newrev, ref)
      end

      it 'does nothing when the branch has no file' do
        stub_new_branch(blob_id: nil)
        expect_no_publish

        described_class.new.perform(project.id, user.id, Gitlab::Git::SHA1_BLANK_SHA, newrev, ref)
      end
    end

    it 'does nothing when the file is the same at both commits' do
      stub_blobs(old_id: 'blob', new_id: 'blob')
      expect_no_publish

      perform
    end

    it 'does nothing when the file is absent from both commits' do
      stub_blobs(old_id: nil, new_id: nil)
      expect_no_publish

      perform
    end

    it 'does nothing when the branch was removed' do
      expect_no_publish

      described_class.new.perform(project.id, user.id, oldrev, Gitlab::Git::SHA1_BLANK_SHA, ref)
    end

    context 'when ai_catalog_dap_factories is off' do
      before do
        stub_feature_flags(ai_catalog_dap_factories: false)
        stub_blobs(old_id: 'blob-before', new_id: 'blob-after')
      end

      it 'syncs instead of publishing' do
        expect(Ai::DapFactory::SyncService).to receive(:new).with(project: project, current_user: user).once
          .and_return(instance_double(Ai::DapFactory::SyncService, execute: ServiceResponse.success))
        expect(Ai::Catalog::SoftwareFactories::PublishService).not_to receive(:new)

        perform
      end

      it 'logs the reason with the Sync message when Sync does not apply the file' do
        allow(Ai::DapFactory::SyncService).to receive(:new).and_return(
          instance_double(Ai::DapFactory::SyncService,
            execute: ServiceResponse.error(message: 'The file is not valid.', reason: :invalid))
        )

        expect(Gitlab::AppJsonLogger).to receive(:warn).with(
          hash_including(
            'message' => 'DAP Factory Sync did not apply the configuration: invalid',
            'gl_project_id' => project.id,
            'error_message' => 'The file is not valid.'
          )
        )

        perform
      end
    end

    it 'does nothing when the Software Factory is off for the project' do
      stub_feature_flags(dap_software_factory: false)
      expect_no_publish

      perform
    end

    it 'does nothing when the project no longer exists' do
      expect_no_publish

      described_class.new.perform(non_existing_record_id, user.id, oldrev, newrev, ref)
    end

    it 'does nothing when the user no longer exists' do
      stub_blobs(old_id: 'blob-before', new_id: 'blob-after')
      expect_no_publish

      described_class.new.perform(project.id, non_existing_record_id, oldrev, newrev, ref)
    end

    context 'when Publish does not publish the file' do
      before do
        stub_blobs(old_id: 'blob-before', new_id: 'blob-after')
      end

      it 'logs the reason' do
        expect_publish(result: ServiceResponse.error(message: 'The file is not valid.', reason: :invalid))

        expect(Gitlab::AppJsonLogger).to receive(:warn).with(
          hash_including(
            'message' => 'Software Factory did not publish the configuration: invalid',
            'gl_project_id' => project.id,
            'error_message' => 'The file is not valid.'
          )
        )

        perform
      end

      it 'raises so that Sidekiq retries when another Sync or Publish holds the lease' do
        expect_publish(result: ServiceResponse.error(message: 'Another Sync', reason: :lease_taken))

        expect(Gitlab::AppJsonLogger).not_to receive(:warn)
        expect { perform }.to raise_error(described_class::LeaseTakenError, 'Another Sync')
      end
    end
  end

  it 'retries after a fixed delay for lease contention and with the default back-off otherwise' do
    retry_in = described_class.sidekiq_retry_in_block

    expect(retry_in.call(1, described_class::LeaseTakenError.new, {})).to eq(described_class::LEASE_RETRY_DELAY.to_i)
    expect(retry_in.call(1, StandardError.new, {})).to be_nil
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [project.id, user.id, oldrev, newrev, ref] }

    before do
      stub_blobs(old_id: 'blob-before', new_id: 'blob-after')
      allow(Ai::Catalog::SoftwareFactories::PublishService).to receive(:new)
        .and_return(instance_double(Ai::Catalog::SoftwareFactories::PublishService, execute: ServiceResponse.success))
    end
  end
end
