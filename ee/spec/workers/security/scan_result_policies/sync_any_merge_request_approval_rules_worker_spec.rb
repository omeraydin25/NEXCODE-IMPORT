# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::SyncAnyMergeRequestApprovalRulesWorker, feature_category: :security_policy_management do
  let_it_be(:merge_request) { create(:ee_merge_request) }

  describe 'concurrency limit scope' do
    it 'caps each top-level group at half of the concurrency limit' do
      expect(described_class.get_concurrency_limit_scope).to include(type: :root_namespace, max_percentage: 0.5)
    end

    describe 'enabled lambda' do
      subject(:enabled) { described_class.get_concurrency_limit_scope[:enabled].call }

      it { is_expected.to be(true) }

      context 'when sync_any_merge_request_approval_rules_worker_concurrency_limit_scope is disabled' do
        before do
          stub_feature_flags(sync_any_merge_request_approval_rules_worker_concurrency_limit_scope: false)
        end

        it { is_expected.to be(false) }
      end
    end
  end

  describe '#perform' do
    subject(:run_worker) { described_class.new.perform(merge_request_id) }

    let(:merge_request_id) { merge_request.id }

    it 'calls SyncAnyMergeRequestRulesService' do
      expect_next_instance_of(
        Security::ScanResultPolicies::SyncAnyMergeRequestRulesService,
        merge_request
      ) do |instance|
        expect(instance).to receive(:execute)
      end

      run_worker
    end

    it 'syncs under the evaluation lease' do
      expect(Security::ScanResultPolicies::MergeRequestEvaluationLease)
        .to receive(:with_lease).with(:sync_any_merge_request_rules, merge_request.id).and_call_original

      run_worker
    end

    context 'when another job holds the evaluation lease', :clean_gitlab_redis_shared_state do
      before do
        Gitlab::ExclusiveLease
          .new("security_policy_mr_evaluation:sync_any_merge_request_rules:#{merge_request.id}", timeout: 1.minute)
          .try_obtain
      end

      it 'does not sync and re-enqueues itself instead of raising', :aggregate_failures do
        expect(Security::ScanResultPolicies::SyncAnyMergeRequestRulesService).not_to receive(:new)
        expect(described_class).to receive(:perform_in)
          .with(Security::ScanResultPolicies::MergeRequestEvaluationLease::BUSY_RETRY_DELAY, merge_request.id)

        expect { run_worker }.not_to raise_error
      end
    end

    context 'when approval_policy_sync_single_evaluation_job is disabled' do
      before do
        stub_feature_flags(approval_policy_sync_single_evaluation_job: false)
      end

      it 'syncs without taking the lease or re-enqueueing', :aggregate_failures do
        expect(Gitlab::ExclusiveLease).not_to receive(:new)
        expect(described_class).not_to receive(:perform_in)
        expect_next_instance_of(Security::ScanResultPolicies::SyncAnyMergeRequestRulesService,
          merge_request) do |service|
          expect(service).to receive(:execute)
        end

        run_worker
      end
    end

    context 'when merge_request does not exist' do
      let(:merge_request_id) { non_existing_record_id }

      it 'does not call SyncAnyMergeRequestRulesService' do
        expect(Security::ScanResultPolicies::SyncAnyMergeRequestRulesService).not_to receive(:new)

        run_worker
      end
    end
  end
end
