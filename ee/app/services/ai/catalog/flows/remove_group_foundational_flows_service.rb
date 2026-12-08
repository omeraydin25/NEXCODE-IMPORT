# frozen_string_literal: true

module Ai
  module Catalog
    module Flows
      # The database removes the project consumers and their triggers through foreign keys.
      # Not authorized here: callers authorize the change that led to it.
      class RemoveGroupFoundationalFlowsService
        # @param group [Namespace]
        # @param catalog_item_ids [Array<Integer>] foundational flow catalog item IDs to remove
        # @param current_user [User, nil]
        def initialize(group, catalog_item_ids:, current_user:)
          @group = group
          @catalog_item_ids = catalog_item_ids
          @current_user = current_user
        end

        def execute
          return if catalog_item_ids.empty?

          service_account_ids = ItemConsumer.group_consumer_service_account_ids(group, catalog_item_ids)

          group.configured_ai_catalog_items.direct.for_catalog_items(catalog_item_ids).delete_all

          remove_service_account_members_from_hierarchy(service_account_ids)
        end

        private

        attr_reader :group, :catalog_item_ids, :current_user

        def remove_service_account_members_from_hierarchy(service_account_ids)
          return if service_account_ids.empty?

          user_id = current_user&.id
          group_id = group.id

          ActiveRecord.after_all_transactions_commit do
            service_account_ids.each do |service_account_id|
              ::Ai::Catalog::DeleteServiceAccountMembersFromHierarchyWorker.perform_async(
                user_id, service_account_id, group_id, { 'skip_authorization' => true }
              )
            end
          end
        end
      end
    end
  end
end
