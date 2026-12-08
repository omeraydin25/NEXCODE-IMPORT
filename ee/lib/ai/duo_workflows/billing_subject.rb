# frozen_string_literal: true

module Ai
  module DuoWorkflows
    module BillingSubject
      module_function

      # @param workflow [Ai::DuoWorkflows::Workflow, nil]
      # @param current_user [User, nil]
      # @return [User, nil]
      def for(workflow:, current_user:)
        return current_user unless workflow
        return workflow.user if workflow.billed_to_person?
        return workflow.service_account if workflow.service_account

        Gitlab::AppLogger.warn(
          message: 'Billing service account missing, billing workflow user',
          ::Labkit::Fields::DUO_WORKFLOW_ID => workflow.id
        )

        workflow.user
      end
    end
  end
end
