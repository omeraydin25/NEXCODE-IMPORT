# frozen_string_literal: true

module Mutations
  module WorkItems
    class EnableAiPlanning < BaseMutation
      graphql_name 'WorkItemEnableAiPlanning'
      description 'Enables AI planning for a work item. ' \
        'Once enabled, AI planning cannot be disabled.'

      authorize :update_work_item, :read_work_item_agent_plan
      authorize_granular_token permissions: :update_work_item,
        boundaries: [
          { boundary_argument: :id, boundary: :resource_parent, boundary_type: :project },
          { boundary_argument: :id, boundary: :resource_parent, boundary_type: :group }
        ]

      argument :id,
        ::Types::GlobalIDType[::WorkItem],
        required: true,
        description: 'Global ID of the work item.'

      field :work_item, ::Types::WorkItemType,
        null: true,
        description: 'Work item after mutation.'

      def resolve(id:)
        work_item = authorized_find!(id: id)

        raise_resource_not_available_error! unless Feature.enabled?(:workplan, work_item.resource_parent&.root_ancestor)
        raise_resource_not_available_error! unless work_item.get_widget(:agent_plan)

        agent_plan = ::WorkItems::AgentPlan.enable_ai_planning_for(work_item)
        track_enable(work_item) if agent_plan.saved_change_to_ai_planning_enabled?

        { work_item: work_item.reset, errors: errors_on_object(agent_plan) }
      end

      private

      def track_enable(work_item)
        ::Gitlab::WorkItems::Instrumentation::TrackingService.track_ai_planning_enable(
          work_item: work_item, current_user: current_user, label: 'plan_cta'
        )
      end

      def find_object(id:)
        GitlabSchema.find_by_gid(id)
      end
    end
  end
end
