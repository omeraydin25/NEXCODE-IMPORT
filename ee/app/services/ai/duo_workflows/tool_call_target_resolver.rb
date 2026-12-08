# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Finds the projects and groups a Duo Workflow tool call names. The Duo Workflow Service's
    # GitLab tools take the MCP server's argument names (`url`, `project_id`, `group_id`), so the
    # MCP resolver reads them as is.
    class ToolCallTargetResolver
      include ::Mcp::Tools::Concerns::GovernanceContainerResolver

      # @param arguments [Hash] the tool call's arguments
      # @return [Array<Project, Group>] the containers found, whether or not the user can read them
      # @raise [ArgumentError] when an argument holds a list, or a malformed URL
      def containers(arguments)
        declared_containers(arguments.with_indifferent_access).containers
      end

      private

      # @note The service's tools take one target per argument, so a list is never resolved.
      def single_value_argument?(_key)
        true
      end
    end
  end
end
