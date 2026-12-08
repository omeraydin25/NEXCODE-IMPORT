# frozen_string_literal: true

module Workforce
  module Sync
    # Starts a sync of a tenant's workforce hierarchy on demand: from the integration page, or when the
    # integration is activated.
    class TriggerService
      # @note Every integration save path must call it after a successful save. Reads saved_change_to_active?.
      # @param integration [Integration] the integration just saved
      def self.execute_on_activation(integration)
        return unless integration.is_a?(::Integrations::Workday) && integration.saved_change_to_active?(to: true)

        new(integration).execute
      end

      # @param integration [Integrations::Workday]
      def initialize(integration)
        @integration = integration
      end

      # @return [ServiceResponse] a success when the sync is started, or an error when the integration is not available
      def execute
        return ServiceResponse.error(message: _('The Workday integration is not available.')) unless available?

        Workforce::SyncHierarchiesWorker.perform_async(integration.id)

        ServiceResponse.success
      end

      private

      attr_reader :integration

      def available?
        integration.persisted? && integration.activated? && Integrations::Workday.available_for_group?(group)
      end

      def group
        integration.group
      end
    end
  end
end
