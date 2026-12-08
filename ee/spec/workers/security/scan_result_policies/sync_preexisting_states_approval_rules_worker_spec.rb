# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesWorker, feature_category: :security_policy_management do
  let_it_be(:merge_request) { create(:ee_merge_request) }

  describe '#perform' do
    subject(:run_worker) { described_class.new.perform(merge_request_id) }

    let(:merge_request_id) { merge_request.id }

    it 'calls sync services' do
      expect_next_instance_of(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesService,
        merge_request) do |instance|
        expect(instance).to receive(:execute)
      end

      expect_next_instance_of(Security::ScanResultPolicies::UpdateLicenseApprovalsService,
        merge_request, nil, true) do |instance|
        expect(instance).to receive(:execute)
      end

      run_worker
    end

    it 'syncs under the evaluation lease' do
      expect(Security::ScanResultPolicies::MergeRequestEvaluationLease)
        .to receive(:with_lease).with(:sync_preexisting_states, merge_request.id).and_call_original

      run_worker
    end

    context 'when another job holds the evaluation lease', :clean_gitlab_redis_shared_state do
      before do
        Gitlab::ExclusiveLease
          .new("security_policy_mr_evaluation:sync_preexisting_states:#{merge_request.id}", timeout: 1.minute)
          .try_obtain
      end

      it 'does not sync and re-enqueues itself instead of raising', :aggregate_failures do
        expect(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesService).not_to receive(:new)
        expect(Security::ScanResultPolicies::UpdateLicenseApprovalsService).not_to receive(:new)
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
        expect_next_instance_of(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesService,
          merge_request) do |service|
          expect(service).to receive(:execute)
        end
        expect_next_instance_of(Security::ScanResultPolicies::UpdateLicenseApprovalsService,
          merge_request, nil, true) do |service|
          expect(service).to receive(:execute)
        end

        run_worker
      end
    end

    context 'when merge_request does not exist' do
      let(:merge_request_id) { non_existing_record_id }

      it 'does not call sync services' do
        expect(Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesService).not_to receive(:new)
        expect(Security::ScanResultPolicies::UpdateLicenseApprovalsService).not_to receive(:new)

        run_worker
      end
    end
  end
end
