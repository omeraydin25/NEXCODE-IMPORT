# frozen_string_literal: true

module Mcp
  module Tools
    module Todos
      class SaveTodoService < Base::GraphqlService
        container_arguments record: { todo_id: ->(id) { ::Todo.find_by_id(id)&.resource_parent } }

        register_version '0.1.0', {
          toolset: :core,
          human_description: 'Mark one of your to-do items as done.',
          description: 'Mark one of your to-do items as done. Pass the numeric todo_id from list_todos ' \
            'and action mark_done. Returns the to-do item with its id, the action that created it, its state, ' \
            'and target URL.',
          input_schema: {
            type: 'object',
            required: %w[todo_id action],
            properties: {
              todo_id: {
                type: 'integer',
                description: 'Numeric ID of the to-do item, from list_todos.'
              },
              action: {
                type: 'string',
                enum: Mcp::Tools::Todos::SaveTodoTool::ACTIONS,
                description: 'Action to perform on the to-do item.'
              }
            }
          },
          annotations: {
            title: 'Update to-do item',
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: true,
            openWorldHint: false
          }
        }

        protected

        def graphql_tool_class
          Mcp::Tools::Todos::SaveTodoTool
        end

        def perform_v0_1_0(arguments)
          execute_graphql_tool(arguments)
        end
      end
    end
  end
end
