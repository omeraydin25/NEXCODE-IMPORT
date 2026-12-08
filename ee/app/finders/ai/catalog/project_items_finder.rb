# frozen_string_literal: true

module Ai
  module Catalog
    # Finds AI catalog items for a specific project
    #
    # Arguments:
    #   current_user - User performing the search (required for feature flag and permission checks)
    #   project - Project to find AI catalog items for
    #   params - Hash containing search parameters:
    #     :managed - Boolean. When true, returns only items managed by the project. Otherwise, also includes
    #                items from the AI Catalog that the project can enable.
    #     :item_types - Array of item types to filter by. E.g.: ['agent', 'flow']
    #     :enabled_by - Array of enablement kinds. Returns items enabled by any of them:
    #                   - :direct: enabled directly in the project
    #                   - :group_inheritance: enabled for all projects in the project's top-level group
    #                     through group inheritance
    #                   - :none: not enabled in either of those ways
    #                   Nil or empty returns items regardless of whether they're enabled.
    #     :search - String to search for in item name and description
    #     :sort - Sort key, one of Item::SORT_SCOPES
    #
    # Returns ActiveRecord::Relation
    class ProjectItemsFinder < BaseContainerItemsFinder
      private

      alias_method :project, :container

      def authorized?
        Ability.allowed?(current_user, :read_ai_catalog_item, project)
      end

      def init_collection
        items = Item.not_deleted.for_project(project)

        return items if params[:managed]

        items.or(available_items)
      end

      def enablement_kinds
        %i[direct group_inheritance]
      end

      def enabled_consumers(kind)
        case kind
        when :direct then direct_consumers
        when :group_inheritance then group_inheritance_consumers
        end
      end

      def direct_consumers
        ItemConsumer.for_projects(project).by_enabled(true)
      end

      def group_inheritance_consumers
        return unless root_ancestor.is_a?(::Group)
        return unless ::Feature.enabled?(:ai_catalog_group_inherited_consumers, root_ancestor)

        ItemConsumer.for_groups(root_ancestor).inheritance.by_enabled(true)
      end
    end
  end
end
