# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::ActiveContext::Code::InitialIndexingService, feature_category: :semantic_code_search do
  let_it_be(:collection) { create(:ai_active_context_collection) }
  let_it_be(:project) { create(:project, :small_repo) }
  let_it_be_with_reload(:repository) do
    create(:ai_active_context_code_repository, state: :pending, project: project)
  end

  let(:logger) { instance_double(::Gitlab::ActiveContext::Logger, info: nil, error: nil) }
  let(:indexed_commit) { project.repository.commit.id }

  before do
    allow(ActiveContext::CollectionCache).to receive(:fetch).and_return(collection)
    allow(ActiveContext::Config).to receive(:logger).and_return(logger)
  end

  def build_log_payload(message, extra_params = {})
    {
      class_name: described_class.to_s,
      message: message,
      ai_active_context_code_repository_id: repository.id,
      project_id: project.id,
      Labkit::Fields::GL_ORGANIZATION_ID => project.organization_id
    }.merge(extra_params).stringify_keys
  end

  describe '.execute' do
    subject(:execute) { described_class.execute(repository) }

    before do
      stub_const("Ai::ActiveContext::Code::IndexingServiceBase::ENQUEUE_BATCH_SIZE", 2)
    end

    it 'calls the indexer with a block and tracks the refs in one batch' do
      expect(repository.state).to eq('pending')

      expect(Ai::ActiveContext::Code::Indexer).to receive(:run!) do |repo, &block|
        expect(repo).to eq(repository)
        block.call('hash1')
        block.call('hash2')

        indexed_commit
      end

      expect(::Ai::ActiveContext::Collections::Code).to receive(:track_refs!)
        .with(hashes: %w[hash1 hash2], routing: repository.project_id)

      expect(logger).to receive(:info).with(build_log_payload('code_indexing_in_progress')).ordered
      expect(logger).to receive(:info).with(
        build_log_payload('initial_indexing_last_queued_item', initial_indexing_last_queued_item: 'hash2')
      ).ordered
      expect(logger).to receive(:info).with(build_log_payload('enqueued_refs', enqueued_refs_count: 2)).ordered
      expect(logger).to receive(:info).with(build_log_payload('embedding_indexing_in_progress')).ordered

      execute

      expect(repository.state).to eq('embedding_indexing_in_progress')
      expect(repository.last_commit).to eq(indexed_commit)
      expect(repository.initial_indexing_last_queued_item).to eq('hash2')
    end

    context 'when the refs fill more than one batch' do
      before do
        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!) do |_repo, &block|
          block.call('hash1')
          block.call('hash2')
          block.call('hash3')

          indexed_commit
        end
      end

      it 'tracks each full batch as it fills, then the last partial batch' do
        expect(::Ai::ActiveContext::Collections::Code).to receive(:track_refs!)
          .with(hashes: %w[hash1 hash2], routing: repository.project_id).ordered
        expect(::Ai::ActiveContext::Collections::Code).to receive(:track_refs!)
          .with(hashes: %w[hash3], routing: repository.project_id).ordered

        execute

        expect(repository.state).to eq('embedding_indexing_in_progress')
        expect(repository.last_commit).to eq(indexed_commit)
        expect(repository.initial_indexing_last_queued_item).to eq('hash3')
      end

      context 'when tracking the last partial batch fails' do
        let(:error) { StandardError.new('Redis error') }

        before do
          allow(::Ai::ActiveContext::Collections::Code).to receive(:track_refs!)
            .with(hashes: %w[hash1 hash2], routing: repository.project_id)
          allow(::Ai::ActiveContext::Collections::Code).to receive(:track_refs!)
            .with(hashes: %w[hash3], routing: repository.project_id)
            .and_raise(error)
        end

        it 'sets state to pending_retry, does not update the last_commit or the last queued item' do
          allow(repository).to receive(:update!).and_call_original
          expect(repository).not_to receive(:update!).with(last_commit: indexed_commit)

          execute

          expect(repository.state).to eq('pending_retry')
          expect(repository.last_error).to eq(error.message)
          expect(repository.last_commit).to be_nil
          expect(repository.initial_indexing_last_queued_item).to be_nil
        end
      end
    end

    context 'when repository is empty' do
      let_it_be(:project) { create(:project, :empty_repo) }
      let_it_be_with_reload(:repository) do
        create(:ai_active_context_code_repository, state: :pending_retry, project: project,
          last_error: 'previous failure')
      end

      it 'sets the repository to ready without running indexer' do
        expect(Ai::ActiveContext::Code::Indexer).not_to receive(:run!)
        expect(::Ai::ActiveContext::Collections::Code).not_to receive(:track_refs!)
        expect(logger).to receive(:info).with(build_log_payload('ready'))

        execute

        expect(repository.state).to eq('ready')
      end

      it 'clears the previous error message' do
        execute

        expect(repository.last_error).to be_nil
      end
    end

    context 'when the repository is retrying after a previous failure' do
      before do
        repository.update!(state: :pending_retry, last_error: 'previous failure')

        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!)
      end

      it 'clears the previous error message on a successful retry' do
        execute

        expect(repository.last_error).to be_nil
      end
    end

    context 'when the indexer yields no ids' do
      before do
        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!).and_return(indexed_commit)
      end

      it 'sets the repository to ready and saves the indexed commit' do
        execute

        expect(repository.state).to eq('ready')
        expect(repository.last_commit).to eq(indexed_commit)
        expect(repository.initial_indexing_last_queued_item).to be_nil
      end
    end

    context 'when indexing fails on the first attempt' do
      let(:error) { StandardError.new('Indexing failed') }

      before do
        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!).and_raise(error)
      end

      it 'sets the repository to pending_retry, clears last_commit, and tracks the error' do
        expect(logger).to receive(:error).with(build_log_payload('pending_retry', last_error: error.message))
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(error, hash_including(ai_active_context_code_repository_id: repository.id))

        execute

        expect(repository.state).to eq('pending_retry')
        expect(repository.last_error).to eq(error.message)
        expect(repository.last_commit).to be_nil
      end
    end

    context 'when the project has been deleted' do
      before do
        project.destroy!
      end

      it 'sets the repository to pending_retry and logs without an organization ID' do
        expect(logger).to receive(:error).with(hash_including(
          'message' => 'pending_retry', 'gl_organization_id' => nil
        ))

        execute

        expect(repository.state).to eq('pending_retry')
      end
    end

    context 'when indexing fails on a retry attempt' do
      let(:error) { StandardError.new('Indexing failed again') }

      before do
        repository.update!(state: :pending_retry, last_error: 'previous failure')

        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!).and_raise(error)
      end

      it 'sets the repository to failed, clears last_commit, and tracks the error' do
        expect(logger).to receive(:error).with(build_log_payload('failed', last_error: error.message))
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(error, hash_including(ai_active_context_code_repository_id: repository.id))

        execute

        expect(repository.state).to eq('failed')
        expect(repository.last_error).to eq(error.message)
        expect(repository.last_commit).to be_nil
      end
    end

    context 'when the indexer is interrupted by a deploy signal on the first attempt' do
      before do
        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!)
          .and_raise(Ai::ActiveContext::Code::IndexerBase::Interrupted)
      end

      it 'restores the repository to pending without recording a failure' do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
        expect(logger).not_to receive(:error)

        execute

        expect(repository.state).to eq('pending')
        expect(repository.last_error).to be_nil
      end
    end

    context 'when the indexer is interrupted by a deploy signal on a retry attempt' do
      before do
        repository.update!(state: :pending_retry, last_error: 'previous failure')

        allow(Ai::ActiveContext::Code::Indexer).to receive(:run!)
          .and_raise(Ai::ActiveContext::Code::IndexerBase::Interrupted)
      end

      it 'restores the repository to pending_retry and clears the stale error' do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)
        expect(logger).not_to receive(:error)

        execute

        expect(repository.state).to eq('pending_retry')
        expect(repository.last_error).to be_nil
      end
    end
  end
end
