# frozen_string_literal: true

module EE
  module Users
    module MergeRequestInteraction
      extend ::Gitlab::Utils::Override

      override :can_update?
      def can_update?
        if current_user && user.duo_code_review_bot?
          return ::Gitlab::Duo::CodeReview.enabled?(user: current_user, container: merge_request.project)
        end

        super
      end

      def applicable_approval_rules
        return [] unless merge_request.project.licensed_feature_available?(:merge_request_approvers)

        merge_request.applicable_approval_rules_for_user(user.id)
      end

      def duo_code_review_last_level_visible?
        user.duo_code_review_bot? && Ability.allowed?(current_user, :update_merge_request, merge_request)
      end

      def merge_request_id
        merge_request.id
      end
    end
  end
end
