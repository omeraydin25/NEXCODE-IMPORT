# frozen_string_literal: true

module Security
  module ScanResultPolicies
    # Runs the evaluation steps that a policy sync used to enqueue as separate jobs per merge request,
    # in their enqueue order. A failing step does not stop the others; the first error is raised at the end.
    class EvaluateMergeRequestService
      STEPS = %i[
        sync_any_merge_request_rules
        sync_preexisting_states
        notify_unenforceable_rules
        unblock_fail_open_rules
      ].freeze

      REPORT_TYPES = %i[scan_finding license_scanning].freeze

      def initialize(merge_request_id:)
        @merge_request_id = merge_request_id
      end

      def execute
        outcomes = { ran: [], skipped: [], busy: [] }
        errors = []

        STEPS.each do |step|
          outcomes[method(step).call] << step
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e, step: step, merge_request_id: merge_request_id)
          errors << e
        end

        raise errors.first if errors.any?

        ServiceResponse.success(payload: outcomes)
      end

      private

      attr_reader :merge_request_id

      def sync_any_merge_request_rules
        merge_request = find_merge_request
        return :skipped unless merge_request && merge_request.project.approval_policy_rules_targeting_commits?

        with_lease_on_primary(:sync_any_merge_request_rules) do |fresh_merge_request|
          SyncAnyMergeRequestRulesService.new(fresh_merge_request).execute
        end
      end

      def sync_preexisting_states
        merge_request = find_merge_request
        return :skipped unless merge_request && merge_request.approval_rules.by_report_types(REPORT_TYPES).any?

        with_lease_on_primary(:sync_preexisting_states) do |fresh_merge_request|
          SyncPreexistingStatesApprovalRulesService.new(fresh_merge_request).execute
          UpdateLicenseApprovalsService.new(fresh_merge_request, nil, true).execute
        end
      end

      # @note Runs as if forced: without policy rules on the merge request the service writes nothing
      def notify_unenforceable_rules
        merge_request = find_merge_request
        return :skipped unless merge_request && ::Security::PolicyAvailability.any_available?(merge_request.project)

        ::Security::UnenforceablePolicyRulesNotificationService.new(merge_request).execute
        :ran
      end

      def unblock_fail_open_rules
        merge_request = find_merge_request
        return :skipped if merge_request.nil? || merge_request.diff_head_pipeline

        UnblockFailOpenApprovalRulesService.new(merge_request: merge_request).execute
        :ran
      end

      # @note These steps ran in `data_consistency :always` jobs, which share the lease with this one. The
      #   reload happens under the lease, so the step reads what the previous holder wrote.
      def with_lease_on_primary(step)
        obtained = MergeRequestEvaluationLease.with_lease(step, merge_request_id) do
          ::Gitlab::Database::LoadBalancing::SessionMap.with_sessions.use_primary do
            merge_request = find_merge_request
            yield merge_request if merge_request
          end
        end

        obtained ? :ran : :busy
      end

      # @note Each step reloads the merge request, as each separate job did
      def find_merge_request
        MergeRequest.find_by_id(merge_request_id)
      end
    end
  end
end
