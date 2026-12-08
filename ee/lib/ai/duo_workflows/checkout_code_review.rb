# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Whether to advertise the checkout_code_review capability, which lets the Duo CLI
    # run /review through its review tool for a project.
    module CheckoutCodeReview
      REVIEW_TOOL_NAME = 'mcp__duo__review'

      module_function

      # @param user [User]
      # @param project [Project, nil]
      # @return [Boolean]
      def advertised?(user:, project:)
        return false unless project
        return false unless Feature.enabled?(:duo_cli_checkout_review, user)
        return false unless review_tool_offered?(project)

        ::Gitlab::Duo::CodeReview.standard_available?(project: project)
      end

      # @param project [Project]
      # @return [Boolean]
      # @note Duo Workflow Service drops a tool with no first-party verdict or a deny, so /review has nothing to call.
      def review_tool_offered?(project)
        verdict = ::Ai::ToolRules::ResolutionService.new(
          namespace: project.root_ancestor, surface: ::Ai::ToolRules::GovernanceSurface::LOCAL, project: project
        ).first_party_verdicts[REVIEW_TOOL_NAME]

        verdict.present? && verdict != ::Ai::ToolRules::Permissions::DENY
      end
      private_class_method :review_tool_offered?
    end
  end
end
