# frozen_string_literal: true

module EE
  module Integrations
    module Actions
      extend ::Gitlab::Utils::Override

      override :update
      def update
        super

        return unless integration.persisted? && integration.errors.empty?

        ::Workforce::Sync::TriggerService.execute_on_activation(integration)
        audit_integration
      end

      override :reset
      def reset
        # A record that was never saved also reports `destroyed?` after `destroy!`.
        was_persisted = integration.persisted?

        integration.delete_workforce_hierarchy if was_persisted && integration.manual_activation?

        super

        audit_integration(:deleted) if was_persisted && integration.destroyed?
      end

      private

      def audit_integration(action = nil)
        ::Integrations::AuditService.new(integration: integration, author: current_user, action: action).execute
      end
    end
  end
end
