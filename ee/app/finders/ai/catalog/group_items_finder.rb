# frozen_string_literal: true

module Ai
  module Catalog
    # Finds AI catalog items available to a group.
    #
    # Returns public items, and restricted items from within its top-level group, plus readable
    # private items owned by projects in the group and its subgroups.
    #
    # Arguments:
    #   current_user - User performing the search (required for feature flag and permission checks)
    #   group - Group to find AI catalog items for
    #   params - Hash containing search parameters:
    #     :item_types - Array of item types to filter by. E.g.: ['agent', 'flow']
    #     :enabled_by - Array of enablement kinds. Returns items enabled by any of them:
    #                   - :inheritance: group inheritance-enabled items for the group.
    #                   - :project_direct: enabled directly in at least one project in the group. The
    #                     group's own configuration of the item is used by a project.
    #                   - :none: not enabled in either of those ways
    #                   Nil or empty returns items regardless of whether they're enabled.
    #     :search - String to search for in item name and description
    #     :sort - Sort key, one of Item::SORT_SCOPES
    #
    # Returns ActiveRecord::Relation
    class GroupItemsFinder < BaseContainerItemsFinder
      private

      alias_method :group, :container

      def authorized?
        Ability.allowed?(current_user, :read_ai_catalog_item, group)
      end

      # @return [ActiveRecord::Relation]
      def init_collection
        Item.from_union([available_items, readable_private_items], remove_duplicates: false)
      end

      # @return [ActiveRecord::Relation]
      def readable_private_items
        Item.not_deleted.in_organization(group.organization).visibility_private
          .for_project(group.all_projects).public_or_visible_to_user(current_user)
      end

      def enablement_kinds
        %i[inheritance project_direct]
      end

      def enabled_consumers(kind)
        case kind
        when :inheritance then inheritance_consumers
        when :project_direct then project_direct_consumers
        end
      end

      # Only top-level groups can have inheritance records.
      def inheritance_consumers
        return unless group.root?
        return unless ::Feature.enabled?(:ai_catalog_group_inherited_consumers, root_ancestor)

        ItemConsumer.for_groups(group).inheritance.by_enabled(true)
      end

      # Replacing a group configuration with inheritance deletes its children, so they are what a
      # project enabling the item through the group means. Only top-level groups have these.
      def project_direct_consumers
        return unless group.root?

        ItemConsumer.for_groups(group).direct.with_any_child_item_consumers
      end

      # The flag is rolled out per project, so group lists show factories only once it is on for everyone.
      def software_factories_enabled?
        ::Feature.enabled?(:ai_catalog_dap_factories, :instance)
      end
    end
  end
end
