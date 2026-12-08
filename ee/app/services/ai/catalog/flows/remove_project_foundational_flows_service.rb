# frozen_string_literal: true

module Ai
  module Catalog
    module Flows
      # The database removes the consumers' triggers.
      # Not authorized here: callers authorize the change that led to it.
      class RemoveProjectFoundationalFlowsService
        # @param projects [Array<Project>, ActiveRecord::Relation<Project>]
        # @param catalog_item_ids [Array<Integer>] foundational flow catalog item IDs to remove
        # @param current_user [User, nil]
        # @param root_service_account_ids [Array<Integer>, nil] from {ItemConsumer.group_consumer_service_account_ids}
        #   for the projects' root groups and the catalog items; looked up when nil
        def initialize(projects, catalog_item_ids:, current_user:, root_service_account_ids: nil)
          @projects = projects.to_a
          @catalog_item_ids = catalog_item_ids
          @current_user = current_user
          @root_service_account_ids = root_service_account_ids
        end

        def execute
          return if projects.empty? || catalog_item_ids.empty?

          # Loaded before the delete below, which would otherwise empty a lazily loaded relation.
          consumers = load_consumers
          service_account_ids = (root_service_account_ids + consumers.filter_map(&:active_service_account_id)).uniq

          ItemConsumer.id_in(consumers.map(&:id)).delete_all if consumers.any?

          remove_memberships(service_account_ids)
        end

        private

        attr_reader :projects, :catalog_item_ids, :current_user

        def project_ids
          projects.map(&:id)
        end

        def load_consumers
          ItemConsumer
            .for_projects(project_ids)
            .direct
            .for_catalog_items(catalog_item_ids)
            .select(:id, :project_id, :parent_item_consumer_id, :service_account_id)
            .preload(:parent_item_consumer) # rubocop:disable CodeReuse/ActiveRecord -- bounded by the given projects
            .to_a
        end

        def root_service_account_ids
          @root_service_account_ids ||= begin
            root_ids = projects.map { |project| project.namespace.traversal_ids.first }.uniq

            ItemConsumer.group_consumer_service_account_ids(root_ids, catalog_item_ids)
          end
        end

        # @note Runs after the consumers are deleted, so the needed check no longer counts them.
        def remove_memberships(service_account_ids)
          return if service_account_ids.empty?

          memberships = ::ProjectMember.in_projects(project_ids).for_users(service_account_ids)

          ::Ai::Catalog::ServiceAccountProjectMemberRemoveService.new(
            memberships, current_user: current_user, skip_authorization: true, skip_subresources: true
          ).execute
        end
      end
    end
  end
end
