# frozen_string_literal: true

module EE
  module Integrations
    module UpdateService
      extend ::Gitlab::Utils::Override

      override :execute
      def execute
        response = super

        if response.success?
          ::Workforce::Sync::TriggerService.execute_on_activation(integration)
          audit_integration
        end

        response
      end

      private

      def audit_integration
        ::Integrations::AuditService.new(integration: integration, author: current_user).execute
      end
    end
  end
end
