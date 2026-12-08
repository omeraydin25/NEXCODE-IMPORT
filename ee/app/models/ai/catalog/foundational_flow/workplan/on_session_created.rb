# frozen_string_literal: true

module Ai
  module Catalog
    class FoundationalFlow
      module Workplan
        module OnSessionCreated
          module_function

          def call(resource:)
            work_item = resource.is_a?(::WorkItem) ? resource : ::WorkItem.find_by_id(resource.id)
            return unless work_item&.get_widget(:agent_plan)

            agent_plan = ::WorkItems::AgentPlan.enable_ai_planning_for(work_item)
            return if agent_plan.errors.empty?

            track_failure(ActiveRecord::RecordInvalid.new(agent_plan), resource)
          rescue StandardError => e
            track_failure(e, resource)
          end

          def track_failure(error, resource)
            ::Gitlab::ErrorTracking.track_exception(error, work_item_id: resource.id)
          end
        end
      end
    end
  end
end
