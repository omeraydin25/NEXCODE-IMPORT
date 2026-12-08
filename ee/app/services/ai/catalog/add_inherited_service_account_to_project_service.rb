# frozen_string_literal: true

module Ai
  module Catalog
    # Adds the service account of an inheritance record to one project when a flow starts,
    # if the project's settings allow the item.
    # AddInheritedServiceAccountMembersToHierarchyWorker adds it in the background, so a flow
    # can start before that has happened.
    class AddInheritedServiceAccountToProjectService
      include Loggable

      def initialize(item_consumer:, service_account:, project:, current_user:)
        @item_consumer = item_consumer
        @service_account = service_account
        @project = project
        @current_user = current_user
      end

      def execute
        return ServiceResponse.success unless add_account?

        response = AddServiceAccountToProjectService.new(service_account, project, current_user: current_user).execute
        log_failure(response) if response.error?

        response
      end

      private

      attr_reader :item_consumer, :service_account, :project, :current_user

      def add_account?
        item_consumer&.inheritance? && service_account &&
          ::Feature.enabled?(:ai_catalog_group_inherited_consumers, item_consumer.group) &&
          ::Ai::Catalog.available_for_project?(project) && !item_consumer.blocked_by_settings_for?(project) &&
          !item_consumer.third_party_flow_blocked_for?(project)
      end

      def log_failure(response)
        ai_catalog_logger.context(consumer: item_consumer).error(
          message: 'Failed to add service account to project',
          error_message: response.message,
          Labkit::Fields::GL_PROJECT_ID => project.id
        )
      end
    end
  end
end
