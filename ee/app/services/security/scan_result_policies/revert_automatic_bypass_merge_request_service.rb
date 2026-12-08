# frozen_string_literal: true

module Security
  module ScanResultPolicies
    # Reverts the automatic approval policy bypasses of a merge request. Manual bypasses are kept.
    class RevertAutomaticBypassMergeRequestService
      # @param security_policy_ids [Array<Integer>, nil] reverts only these policies' bypasses; nil reverts all
      def initialize(merge_request:, current_user:, security_policy_ids: nil)
        @merge_request = merge_request
        @current_user = current_user
        @security_policy_ids = security_policy_ids
      end

      def execute
        return error('Automatic bypass is not available', :not_available) unless available?

        deleted_rows = automatic_bypass_events.delete_all_returning(:security_policy_id, :merge_request_diff_id)
        return error('No automatic bypasses to revert', :no_automatic_bypasses) if deleted_rows.empty?

        reverted_policy_ids = deleted_rows.map { |row| row.fetch('security_policy_id') }
        security_policies = Security::Policy.id_in(reverted_policy_ids)
          .including_security_policy_management_project.index_by(&:id)

        deleted_rows.each do |row|
          security_policy = security_policies[row.fetch('security_policy_id')]
          next unless security_policy

          audit_revert(security_policy: security_policy, merge_request_diff_id: row.fetch('merge_request_diff_id'))
        end

        trigger_merge_request_update_subscriptions

        ServiceResponse.success(payload: { merge_request: merge_request, security_policies: security_policies.values })
      end

      private

      delegate :project, to: :merge_request
      attr_reader :merge_request, :current_user, :security_policy_ids

      def automatic_bypass_events
        events = merge_request.approval_policy_merge_request_bypass_events.automatic
        security_policy_ids.nil? ? events : events.for_security_policies(security_policy_ids)
      end

      def available?
        AutomaticMergeRequestBypass.enabled?(project)
      end

      def audit_revert(security_policy:, merge_request_diff_id:)
        ::Gitlab::Audit::Auditor.audit(
          name: 'security_policy_merge_request_automatic_bypass_reverted',
          author: current_user,
          scope: security_policy.security_policy_management_project,
          target: security_policy,
          message: "Automatic bypass of security policy #{security_policy.name} in merge request " \
            "(#{project.full_path}!#{merge_request.iid}) has been reverted",
          additional_details: {
            project_id: project.id,
            security_policy_name: security_policy.name,
            security_policy_id: security_policy.id,
            branch_name: merge_request.target_branch,
            merge_request_id: merge_request.id,
            merge_request_iid: merge_request.iid,
            merge_request_diff_id: merge_request_diff_id
          }
        )
      end

      def trigger_merge_request_update_subscriptions
        GraphqlTriggers.merge_request_approval_state_updated(merge_request)
        GraphqlTriggers.merge_request_merge_status_updated(merge_request)
      end

      def error(message, reason)
        ServiceResponse.error(message: message, reason: reason)
      end
    end
  end
end
