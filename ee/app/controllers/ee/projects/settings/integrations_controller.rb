# frozen_string_literal: true

module EE
  module Projects
    module Settings
      module IntegrationsController
        extend ::Gitlab::Utils::Override

        override :update
        def update
          super

          return unless integration.persisted? && integration.errors.empty?

          ::Integrations::AuditService.new(integration: integration, author: current_user).execute
        end
      end
    end
  end
end
