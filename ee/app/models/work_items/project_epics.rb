# frozen_string_literal: true

module WorkItems
  # Decides if projects can use work item epics.
  module ProjectEpics
    class << self
      # @note A project in a group follows the answer of its group.
      # @param container [Project, Group]
      # @return [Boolean]
      def enabled_for?(container)
        case container
        when ::Group
          enabled_for_group?(container)
        when ::Project
          return enabled_for_group?(container.group) if container.group

          container.licensed_feature_available?(:epics) &&
            ::Feature.enabled?(:project_work_item_epics, container, type: :beta)
        else
          false
        end
      end

      private

      def enabled_for_group?(group)
        return false unless group.licensed_feature_available?(:epics)

        [group.root_ancestor, group].uniq.any? do |actor|
          ::Feature.enabled?(:project_work_item_epics, actor, type: :beta)
        end
      end
    end
  end
end
