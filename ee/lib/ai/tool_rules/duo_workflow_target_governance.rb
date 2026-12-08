# frozen_string_literal: true

module Ai
  module ToolRules
    # McpGovernance's strictest-wins resolution for a Duo Workflow tool call. The caller gates it on
    # `duo_workflow_target_tool_governance` for the session, so the MCP server's per-container flag
    # does not apply here.
    class DuoWorkflowTargetGovernance < McpGovernance
      # @param _container [Project, Group]
      # @return [Boolean]
      def self.governs?(_container)
        true
      end
    end
  end
end
