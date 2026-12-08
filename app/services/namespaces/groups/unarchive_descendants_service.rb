# frozen_string_literal: true

module Namespaces
  module Groups
    # Clears the archived flag on all subgroups and projects of a group, so they inherit the group's state.
    # Writes with update_all, skipping callbacks and validations.
    class UnarchiveDescendantsService
      def initialize(group)
        @group = group
      end

      def execute
        unarchive_descendant_groups
        unarchive_all_projects
      end

      private

      attr_reader :group

      # rubocop: disable CodeReuse/ActiveRecord -- moved from Group; new scopes would grow other omniscient classes
      def unarchive_descendant_groups
        NamespaceSetting.where(namespace_id: group.descendant_ids, archived: true).update_all(archived: false)
        Namespace.where(id: group.descendant_ids, state: :archived).update_all(state: :ancestor_inherited)
      end

      def unarchive_all_projects
        archived_projects = Project
          .joins(:namespace)
          .where("namespaces.traversal_ids @> '{?}'", group.id)

        archived_projects.where(archived: true).update_all(archived: false)
        Namespace.where(id: archived_projects.select(:project_namespace_id), state: :archived)
          .update_all(state: :ancestor_inherited)
      end
      # rubocop: enable CodeReuse/ActiveRecord
    end
  end
end
