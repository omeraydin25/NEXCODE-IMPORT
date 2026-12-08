# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::EvaluateMergeRequestWorker, feature_category: :security_policy_management do
  let_it_be(:merge_request) { create(:ee_merge_request) }

  it 'has the attributes of the jobs it replaces, under one concurrency limit', :aggregate_failures do
    expect(described_class.get_data_consistency_per_database.values).to all(eq(:sticky))
    expect(described_class).to be_idempotent
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
    expect(described_class.get_deduplication_options).to include(if_deduplicated: :reschedule_once)
    expect(described_class.get_concurrency_limit).to eq(300)
    expect(described_class.get_concurrency_limit_scope).to include(type: :root_namespace, max_percentage: 0.5)
  end

  describe 'concurrency limit scope' do
    subject(:enabled) { described_class.get_concurrency_limit_scope[:enabled].call }

    it { is_expected.to be(true) }

    context 'when sync_any_merge_request_approval_rules_worker_concurrency_limit_scope is disabled' do
      before do
        stub_feature_flags(sync_any_merge_request_approval_rules_worker_concurrency_limit_scope: false)
      end

      it { is_expected.to be(false) }
    end
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [merge_request.id] }
  end

  describe '#perform' do
    subject(:run_worker) { worker.perform(merge_request_id) }

    let(:worker) { described_class.new }
    let(:merge_request_id) { merge_request.id }
    let(:payload) { { ran: %i[notify_unenforceable_rules], skipped: %i[sync_any_merge_request_rules], busy: [] } }

    before do
      allow_next_instance_of(Security::ScanResultPolicies::EvaluateMergeRequestService) do |service|
        allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: payload))
      end
    end

    it 'evaluates the merge request and logs the steps', :aggregate_failures do
      expect_next_instance_of(Security::ScanResultPolicies::EvaluateMergeRequestService,
        merge_request_id: merge_request.id) do |service|
        expect(service).to receive(:execute).and_return(ServiceResponse.success(payload: payload))
      end
      expect(worker).to receive(:log_hash_metadata_on_done)
        .with({ ran: 'notify_unenforceable_rules', skipped: 'sync_any_merge_request_rules', busy: '' })
      expect(described_class).not_to receive(:perform_in)

      run_worker
    end

    context 'when a step lease was busy' do
      let(:payload) { { ran: [], skipped: [], busy: %i[sync_any_merge_request_rules] } }

      it 're-enqueues the evaluation after a short delay instead of raising' do
        expect(described_class).to receive(:perform_in)
          .with(Security::ScanResultPolicies::MergeRequestEvaluationLease::BUSY_RETRY_DELAY, merge_request.id)

        run_worker
      end
    end

    context 'when a step fails' do
      before do
        allow_next_instance_of(Security::ScanResultPolicies::EvaluateMergeRequestService) do |service|
          allow(service).to receive(:execute).and_raise(ActiveRecord::QueryCanceled)
        end
      end

      it 'raises so that Sidekiq retries the job' do
        expect { run_worker }.to raise_error(ActiveRecord::QueryCanceled)
      end
    end

    context 'when the merge request does not exist' do
      let(:merge_request_id) { non_existing_record_id }

      it 'does nothing' do
        expect(Security::ScanResultPolicies::EvaluateMergeRequestService).not_to receive(:new)

        run_worker
      end
    end
  end
end
