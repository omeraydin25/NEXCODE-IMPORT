# frozen_string_literal: true

module Security
  module ScanResultPolicies
    class AutomaticMergeRequestBypass
      class << self
        # @param project [Project]
        # @return [Boolean]
        def enabled?(project)
          ::Feature.enabled?(:merge_request_approval_policy_auto_bypass, project) &&
            project.licensed_feature_available?(:security_orchestration_policies)
        end

        # @param user [User, nil] the merge request author
        # @return [Boolean] whether the user is a bot that can be bypassed automatically
        def eligible_author?(user)
          user.present? &&
            (user.service_account? || user.project_bot?) &&
            !user.composite_ai_service_account?
        end
      end
    end
  end
end
