# frozen_string_literal: true

module Security
  module ScanResultPolicies
    # Decides which approval policies of a merge request stay bypassed automatically for its
    # latest diff. Recording and reverting the bypasses is left to the two bypass services.
    class RecheckAutomaticBypassService
      include ::Gitlab::Utils::StrongMemoize

      def initialize(merge_request:)
        @merge_request = merge_request
      end

      def execute
        return error('Automatic bypass is not available', :not_available) unless available?
        return error('Merge request is not open', :not_open) unless merge_request.open?

        if commits_by_author?
          revert(bypassed_policy_ids - allowed_policies.map(&:id))
          bypass(pending_policies)
        else
          revert(bypassed_policy_ids)
        end

        ServiceResponse.success
      end

      private

      attr_reader :merge_request

      delegate :project, :author, :merge_request_diff, to: :merge_request

      def available?
        AutomaticMergeRequestBypass.enabled?(project)
      end

      # @note A bypass for the latest diff was checked against the same commits, so the commits
      #   are only loaded when a policy still has to be bypassed for that diff.
      def commits_by_author?
        pending_policies.empty? || commits_checker.signed_by_user?
      end

      # @return [Array<Security::Policy>] policies whose bypass_settings list the author and that
      #   were not bypassed manually
      def allowed_policies
        return [] unless merge_request_diff&.persisted? && AutomaticMergeRequestBypass.eligible_author?(author)

        merge_request.security_policies_with_bypass_settings(preload_bypass_events: false).select do |policy|
          manually_bypassed_policy_ids.exclude?(policy.id) &&
            BotBypassChecker.new(bypass_settings: policy.bypass_settings, user: author).bypass_allowed?
        end
      end
      strong_memoize_attr :allowed_policies

      # @return [Array<Security::Policy>] allowed policies without an automatic bypass for the latest diff
      def pending_policies
        allowed_policies.reject { |policy| current_policy_ids.include?(policy.id) }
      end
      strong_memoize_attr :pending_policies

      # @note Manual bypasses have no merge request diff.
      def bypass_event_rows
        merge_request.approval_policy_merge_request_bypass_events.pluck_policy_and_diff_ids
      end
      strong_memoize_attr :bypass_event_rows

      def bypassed_policy_ids
        bypass_event_rows.filter_map { |policy_id, diff_id| policy_id if diff_id }
      end
      strong_memoize_attr :bypassed_policy_ids

      def manually_bypassed_policy_ids
        bypass_event_rows.filter_map { |policy_id, diff_id| policy_id if diff_id.nil? }.to_set
      end
      strong_memoize_attr :manually_bypassed_policy_ids

      def current_policy_ids
        latest_diff_id = merge_request.latest_merge_request_diff_id

        bypass_event_rows.filter_map { |policy_id, diff_id| policy_id if diff_id && diff_id == latest_diff_id }.to_set
      end
      strong_memoize_attr :current_policy_ids

      def commits_checker
        AutomaticBypassCommitsChecker.new(merge_request: merge_request, user: author)
      end
      strong_memoize_attr :commits_checker

      # @note A pending policy that is already bypassed automatically was bypassed for an older diff.
      def bypass(security_policies)
        return if security_policies.empty?

        policies_to_move, policies_to_record = security_policies.partition do |policy|
          bypassed_policy_ids.include?(policy.id)
        end

        AutomaticBypassMergeRequestService.new(
          merge_request: merge_request, current_user: author, security_policies: policies_to_record,
          policies_to_move: policies_to_move
        ).execute
      end

      def revert(security_policy_ids)
        return if security_policy_ids.empty?

        RevertAutomaticBypassMergeRequestService.new(
          merge_request: merge_request, current_user: author, security_policy_ids: security_policy_ids
        ).execute
      end

      def error(message, reason)
        ServiceResponse.error(message: message, reason: reason)
      end
    end
  end
end
