# frozen_string_literal: true

module Mcp
  module Tools
    module UserMemory
      class GetUserMemoryService < Base::CustomService
        include ScopedMemory

        register_version VERSIONS[:v0_1_0], {
          toolset: :duo_agent_platform,
          human_description: 'Get your saved personal preferences for GitLab Duo.',
          description: "Get the user's saved memory: personal preferences, in Markdown, that you follow across " \
            'sessions. Returns null content when nothing is saved.',
          annotations: {
            title: 'Get user memory',
            readOnlyHint: true,
            idempotentHint: true,
            openWorldHint: false
          },
          input_schema: {
            type: 'object',
            required: [],
            properties: SCOPE_SCHEMA_PROPERTIES
          }
        }

        protected

        def granular_permissions
          [:read_ai_user_memory]
        end

        override :perform_default
        def perform_default(arguments = {})
          scope = memory_scope(arguments)
          service = memory_service
          return unavailable_response unless service.container(scope)

          content = service.read(scope)
          success_response(content: content, version: memory_version(content))
        end
      end
    end
  end
end
