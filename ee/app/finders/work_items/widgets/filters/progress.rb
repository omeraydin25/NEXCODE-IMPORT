# frozen_string_literal: true

module WorkItems
  module Widgets
    module Filters
      class Progress
        def self.filter(relation, params)
          min = params.dig(:progress_widget, :greater_than_or_equal_to)
          max = params.dig(:progress_widget, :less_than_or_equal_to)

          return relation unless min || max

          progresses = scope_to_parent(::WorkItems::Progress.with_progress_between(min, max), params.parent)

          relation.id_in(progresses.select(:issue_id))
        end

        # @note The outer query already limits results to the parent. For projects, this scope lets
        #   the subquery use the namespace_id index. Group parents still scan work_item_progresses,
        #   so their cost grows with progress adoption, not with the group.
        def self.scope_to_parent(progresses, parent)
          case parent
          when ::Project then progresses.in_namespace(parent.project_namespace_id)
          when ::Group then progresses.in_root_namespace_hierarchy(parent.root_ancestor)
          else progresses
          end
        end
        private_class_method :scope_to_parent
      end
    end
  end
end
