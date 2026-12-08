# frozen_string_literal: true

module Mcp
  module Tools
    module Todos
      class SaveTodoTool < Mcp::Tools::Base::GraphqlTool
        ACTIONS = %w[mark_done].freeze

        register_version VERSIONS[:v0_1_0], {
          operation_name: 'todoMarkDone',
          graphql_operation: load_graphql('todos/mark_todo_done.mutation.graphql')
        }

        def governed_containers
          []
        end

        def build_variables
          { input: { id: ::Gitlab::GlobalId.build(model_name: 'Todo', id: params[:todo_id]).to_s } }
        end

        private

        def process_result(result)
          # TodoMarkDonePayload.todo is non-null, so a token without read_todo nulls the payload after the write.
          return mutation_response_without_details('Operation returned no data') if read_denied_after_write?

          if resource_access_denied?(result)
            return ::Mcp::Tools::Base::Response.error(
              ::Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR,
              reason: ::Mcp::Tools::Base::Response::Reason::UNAUTHORIZED
            )
          end

          processed_result = super
          return processed_result if processed_result[:isError]

          todo = processed_result[:structuredContent]['todo']
          todo['id'] = ::GlobalID.parse(todo['id']).model_id.to_i

          formatted_content = [{ type: 'text', text: Gitlab::Json.dump(todo) }]
          ::Mcp::Tools::Base::Response.success(formatted_content, todo)
        end

        def read_denied_after_write?
          Array(::Current.granular_denied_permissions).map(&:to_sym) == [:read_todo]
        end
      end
    end
  end
end
