# frozen_string_literal: true

module Workforce
  module Sync
    # Runs one sync of a tenant's workforce hierarchy from its Workday integration, scheduled or manual.
    class TenantSyncService
      # @param integration [Integrations::Workday]
      def initialize(integration)
        @integration = integration
      end

      # @return [ServiceResponse] a success with the hierarchy and the `run` response of the sync, whether the run
      #   succeeded or failed, or an error with `reason` `:unavailable` when nothing ran
      # @raise [ActiveRecord::ActiveRecordError] when the run fails to write, so Sidekiq retries it
      def execute
        unless available?
          return ServiceResponse.error(message: _('The Workday integration is not available.'), reason: :unavailable)
        end

        hierarchy = Workforce::Hierarchy.find_or_create_for_integration!(integration)
        run = RunService.new(hierarchy, source: Workforce::Sources::Workday.new(integration)).execute

        ServiceResponse.success(payload: { hierarchy: hierarchy, run: run })
      end

      private

      attr_reader :integration

      def available?
        integration.activated? && group.present? && Integrations::Workday.available_for_group?(group)
      end

      def group
        integration.group
      end
    end
  end
end
