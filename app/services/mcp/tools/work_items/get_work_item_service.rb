# frozen_string_literal: true

module Mcp
  module Tools
    module WorkItems
      class GetWorkItemService < Base::GraphqlService
        register_version VERSIONS[:v0_1_0], {
          toolset: :work_items,
          human_description: 'Get a work item from a GitLab group or project.',
          description:
            'Get a single work item (issue, epic, task, incident, objective, key result) with its ' \
            'type, dates, assignees, labels, milestone, and parent. Optionally include its notes, ' \
            'its discussions, or the merge requests related to it. Identify the work item by url, or by ' \
            'work_item_iid plus group_id or project_id. Features the work item type does not ' \
            'support are null. When the work item has an agent plan (Premium and Ultimate, with the workplan ' \
            'feature flag enabled), the agent plan feature includes its Markdown content and readiness score.',
          input_schema: {
            type: 'object',
            properties: {
              url: {
                type: 'string',
                description: 'GitLab URL of the work item (a /-/work_items/, /-/issues/, or /-/epics/ URL). ' \
                  'Provide this, or work_item_iid with group_id or project_id.'
              },
              group_id: {
                type: 'string',
                description: 'ID or path of the group. Required if URL and project_id are not provided.'
              },
              project_id: {
                type: 'string',
                description: 'ID or path of the project. Required if URL and group_id are not provided.'
              },
              work_item_iid: {
                type: 'integer',
                description: 'Internal ID of the work item. Required if url is not provided.'
              },
              include: {
                type: 'array',
                items: {
                  type: 'string',
                  enum: %w[notes discussions related_merge_requests]
                },
                maxItems: 3,
                description: 'Associated data to return with the work item. You can request several ' \
                  'facets in one call. notes and discussions return the same notes, as a list or as threads, ' \
                  'and cannot be combined. ' \
                  'notes returns up to 100 notes per call and paginates with the notes_* ' \
                  'parameters; for the newest notes, use notes_last without notes_first or ' \
                  'notes_after. discussions returns threads with their resolvable and resolved ' \
                  'state and the notes of each thread, and paginates forward with the ' \
                  'discussions_* parameters; use it for thread structure or unresolved threads. ' \
                  'An unresolved thread has resolvable true and resolved false. Use notes for a ' \
                  'flat chronological history. related_merge_requests paginates with the ' \
                  'related_merge_requests_* parameters and is empty for group-level work items ' \
                  'such as epics.'
              },
              **Mcp::Tools::Concerns::CursorPagination.input_schema_params(
                items: 'notes',
                params: %i[first after last before],
                prefix: 'notes_',
                applies_to: 'notes is in include'
              ),
              **Mcp::Tools::Concerns::CursorPagination.input_schema_params(
                items: 'discussions',
                prefix: 'discussions_',
                applies_to: 'discussions is in include'
              ),
              discussions_filter: {
                type: 'string',
                enum: ::UserPreference::NOTES_FILTERS.keys.map(&:to_s),
                description: 'Which discussions to return: all_notes, only_comments to leave out ' \
                  'system notes, or only_activity for system notes only. ' \
                  'Applies only when discussions is in include.'
              },
              **Mcp::Tools::Concerns::CursorPagination.input_schema_params(
                items: 'related merge requests',
                prefix: 'related_merge_requests_',
                applies_to: 'related_merge_requests is in include'
              )
            }
          },
          annotations: {
            title: 'Get work item',
            readOnlyHint: true,
            idempotentHint: true,
            openWorldHint: false
          }
        }

        RENAMED_PARAMETERS = {
          'mr_page_size' => 'related_merge_requests_first',
          'mr_pagination_cursor' => 'related_merge_requests_after'
        }.freeze

        protected

        def graphql_tool_class
          Mcp::Tools::WorkItems::GetWorkItemTool
        end

        def perform_v0_1_0(arguments)
          execute_graphql_tool(arguments)
        end

        override :perform_default
        def perform_default(arguments = {})
          perform_v0_1_0(arguments)
        end

        override :renamed_parameters
        def renamed_parameters
          RENAMED_PARAMETERS
        end
      end
    end
  end
end

Mcp::Tools::WorkItems::GetWorkItemService.prepend_mod
