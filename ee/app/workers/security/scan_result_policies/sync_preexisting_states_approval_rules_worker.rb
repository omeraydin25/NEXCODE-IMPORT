# frozen_string_literal: true

module Security
  module ScanResultPolicies
    class SyncPreexistingStatesApprovalRulesWorker
      include ApplicationWorker

      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      data_consistency :always
      concurrency_limit -> { 200 }

      queue_namespace :security_scans
      feature_category :security_policy_management

      def perform(merge_request_id)
        merge_request = MergeRequest.find_by_id(merge_request_id)
        return unless merge_request

        unless Feature.enabled?(:approval_policy_sync_single_evaluation_job, merge_request.project)
          return sync(merge_request)
        end

        obtained = MergeRequestEvaluationLease.with_lease(:sync_preexisting_states, merge_request.id) do
          sync(merge_request)
        end
        self.class.perform_in(MergeRequestEvaluationLease::BUSY_RETRY_DELAY, merge_request_id) unless obtained
      end

      private

      def sync(merge_request)
        Security::ScanResultPolicies::SyncPreexistingStatesApprovalRulesService.new(merge_request).execute
        Security::ScanResultPolicies::UpdateLicenseApprovalsService.new(merge_request, nil, true).execute
      end
    end
  end
end
