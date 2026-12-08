# frozen_string_literal: true

module Mcp
  module Tools
    module DuoWorkflows
      class ListDuoAgentsAndFlowsService < Base::GraphqlService
        include Availability

        ITEM_TYPES = [::Ai::Catalog::Item::AGENT_TYPE, ::Ai::Catalog::Item::FLOW_TYPE,
          ::Ai::Catalog::Item::THIRD_PARTY_FLOW_TYPE].map(&:to_s).freeze

        register_version VERSIONS[:v0_1_0], {
          toolset: :duo_agent_platform,
          human_description: 'List the GitLab Duo agents and flows in a project.',
          description: <<~DESC.strip,
            List the GitLab Duo agents, flows and external agents enabled in a project, plus
            the project's foundational chat agents. Identify the project with exactly one of url
            or project_id.

            Call this before start_duo_session rather than guessing a flow: the available
            agents and flows are configured per project, and their ids differ between
            projects.

            Each entry carries can_start_session, which is true for a flow you have permission to
            run, and for a foundational chat agent when you can run sessions in CI in this project,
            or, for an agent that runs without a CI job, when you can use GitLab Duo Agentic Chat.
            GitLab Duo itself, other agents and external agents are listed for discovery and are
            never startable, and a flow you cannot execute, or whose version is unreleased or still
            a draft, is listed as not startable too. Without GitLab Ultimate, a foundational chat
            agent that requires it is either left out or listed as not startable. Only startable
            flows carry the ai_catalog_item_consumer_id that start_duo_session takes; a foundational
            chat agent is started by passing its workflow_definition as agent.

            Items that are configured but disabled are dropped after the page is fetched,
            so a page can hold fewer entries than requested, or none at all, while
            pageInfo.hasNextPage is still true. Keep paging until hasNextPage is false
            instead of stopping at an empty page.

            Set include_triggers to check what starts each flow automatically, or why a flow did
            not run. Each entry then carries enabled and a triggers list: the events or schedule
            that start it, whether each trigger is active, and its last run. Disabled items are
            kept in this mode, with enabled false, because a disabled flow does not run on its
            triggers. triggers is null when you or your token cannot read triggers in the project.
            For an inherited item, last_run leaves out the sessions its triggers started, so a null
            last_run there does not mean a trigger never ran.

            The foundational chat agents are returned with the first page only, since they are
            a fixed list rather than part of the paginated project results. They are
            omitted unless agents are included, and they come in addition to first, so the
            first page can hold more entries than asked for. They are governed by the
            project's top-level group on GitLab.com and by the organization on GitLab
            Self-Managed, not by the project, and they carry a workflow_definition rather
            than an ai_catalog_item_consumer_id.
          DESC
          input_schema: {
            type: 'object',
            properties: {
              url: {
                type: 'string',
                description: 'GitLab URL of the project to list agents and flows for.'
              },
              project_id: {
                type: 'string',
                description: 'Numeric ID or full path of the project to list agents and flows for.'
              },
              item_type: {
                type: 'string',
                description: 'Return only one kind of item. All kinds are returned when omitted.',
                enum: ITEM_TYPES
              },
              include_triggers: {
                type: 'boolean',
                description: 'Return the triggers of each item, and keep disabled items in the list.'
              },
              **Mcp::Tools::Concerns::CursorPagination.input_schema_params(items: 'agents and flows')
            },
            required: []
          },
          annotations: {
            title: 'List Duo agents and flows',
            readOnlyHint: true,
            idempotentHint: true,
            openWorldHint: false
          }
        }

        protected

        override :perform_default
        def perform_default(arguments = {})
          execute_graphql_tool(arguments)
        end

        private

        def graphql_tool_class
          Mcp::Tools::DuoWorkflows::ListDuoAgentsAndFlowsTool
        end
      end
    end
  end
end
