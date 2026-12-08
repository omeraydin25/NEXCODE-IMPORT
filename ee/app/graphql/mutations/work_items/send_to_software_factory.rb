# frozen_string_literal: true

module Mutations
  module WorkItems
    class SendToSoftwareFactory < BaseMutation
      graphql_name 'WorkItemSendToSoftwareFactory'
      description 'Sends a work item to the Software Factory. Enables AI planning for the work item, ' \
        'then sets the triage status of `.gitlab-dap-factory.yml` on the default branch of the project. ' \
        'Once enabled, AI planning cannot be disabled. ' \
        'Available only when the `dap_software_factory` feature flag is enabled for the project ' \
        'or its top-level group.'

      authorize :update_work_item
      # The factory runs in a project, so only a project boundary is declared.
      authorize_granular_token permissions: :update_work_item,
        boundary_argument: :id, boundary: :resource_parent, boundary_type: :project

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      argument :id,
        ::Types::GlobalIDType[::WorkItem],
        required: true,
        description: 'Global ID of the work item.'

      field :work_item, ::Types::WorkItemType,
        null: true,
        scopes: [:api, :ai_workflows],
        description: 'Work item after mutation.'

      def resolve(id:)
        work_item = authorized_find!(id: id)

        result = ::Ai::DapFactory::SendWorkItemService.new(work_item, current_user: current_user).execute
        raise_resource_not_available_error! if result.reason.in?(%i[forbidden not_available])

        {
          work_item: result.success? ? result.payload[:work_item] : work_item.reset,
          errors: result.error? ? Array(result.message) : []
        }
      end

      private

      def find_object(id:)
        GitlabSchema.object_from_id(id, expected_type: ::WorkItem).sync
      end
    end
  end
end
