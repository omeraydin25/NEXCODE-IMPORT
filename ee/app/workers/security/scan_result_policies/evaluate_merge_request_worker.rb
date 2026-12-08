# frozen_string_literal: true

module Security
  module ScanResultPolicies
    class EvaluateMergeRequestWorker
      include ApplicationWorker
      prepend ::Geo::SkipSecondary

      # The steps that ran in `data_consistency :always` jobs force the primary themselves
      data_consistency :sticky
      idempotent!
      deduplicate :until_executed, if_deduplicated: :reschedule_once
      concurrency_limit -> { 300 }
      concurrency_limit_scope :root_namespace, max_percentage: 0.5,
        enabled: -> {
          Feature.enabled?(:sync_any_merge_request_approval_rules_worker_concurrency_limit_scope, :instance)
        }

      feature_category :security_policy_management

      def perform(merge_request_id, _params = {})
        merge_request = MergeRequest.find_by_id(merge_request_id)
        return unless merge_request

        # Runs the queries of up to four former jobs, which had the default limit of 100 each
        Gitlab::QueryLimiting.disable!('https://gitlab.com/gitlab-org/gitlab/-/work_items/644398', new_threshold: 400)

        result = EvaluateMergeRequestService.new(merge_request_id: merge_request.id).execute
        log_hash_metadata_on_done(result.payload.transform_values { |steps| steps.join(',') })

        return if result.payload[:busy].empty?

        self.class.perform_in(MergeRequestEvaluationLease::BUSY_RETRY_DELAY, merge_request_id)
      end
    end
  end
end
