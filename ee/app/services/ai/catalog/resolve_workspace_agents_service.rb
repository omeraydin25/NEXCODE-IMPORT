# frozen_string_literal: true

module Ai
  module Catalog
    # Reads the workspace agents of a Duo Workflow session, the `.agents/agents/` files on the default branch of its
    # project, as the sub-items of a catalog_items schema 2 answer.
    class ResolveWorkspaceAgentsService
      WORKSPACE_SOURCE = 'workspace'

      def initialize(workflow:, current_user:)
        @workflow = workflow
        @current_user = current_user
      end

      def execute
        ServiceResponse.success(
          payload: { schema_version: ResolveWorkflowItemsService::SCHEMA_VERSION_2, item: { sub_items: sub_items } }
        )
      end

      private

      attr_reader :workflow, :current_user

      def sub_items
        project = workflow.project
        return [] unless project
        return [] unless Feature.enabled?(:dap_workspace_agents, current_user)
        return [] unless Ability.allowed?(current_user, :read_code, project)

        # Raises on a failed read: DWS retries the 500 it gets, but takes an empty list as the answer.
        ::Gitlab::DuoWorkflow::WorkspaceAgentsReader.new(project).agents!.map { |agent| sub_item(agent) }
      end

      # @note item_type is agent, as for an AI Catalog agent, so source is what tells them apart.
      def sub_item(agent)
        {
          source: WORKSPACE_SOURCE,
          item_type: 'agent',
          item_id: agent['name'],
          name: agent['name'],
          description: agent['description'],
          definition_kind: ResolveWorkflowItemsService::INLINE_DEFINITION,
          definition: { prompt: agent['prompt'], toolset: agent['toolset'] }
        }
      end
    end
  end
end
