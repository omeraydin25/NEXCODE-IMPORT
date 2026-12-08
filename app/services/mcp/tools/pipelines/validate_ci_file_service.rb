# frozen_string_literal: true

module Mcp
  module Tools
    module Pipelines
      class ValidateCiFileService < Base::GraphqlService
        register_version '0.1.0', {
          toolset: :ci,
          human_description: 'Check a .gitlab-ci.yml file for errors.',
          description: 'Validate a .gitlab-ci.yml CI/CD configuration for syntax and structure, ' \
            'without running a pipeline. Identify the project with exactly one of url or project_id. ' \
            'Pass ref to resolve include: entries against a specific branch or tag; omit to use the ' \
            "project's default branch.",
          annotations: {
            title: 'Validate CI file',
            readOnlyHint: true,
            idempotentHint: true,
            openWorldHint: false
          },
          input_schema: {
            type: 'object',
            required: %w[content],
            properties: {
              url: {
                type: 'string',
                description: 'GitLab URL of the project. Provide this, or project_id.'
              },
              project_id: {
                type: 'string',
                description: 'ID or full path of the project. Provide this, or url.'
              },
              content: {
                type: 'string',
                description: 'CI/CD YAML content to validate.'
              },
              ref: {
                type: 'string',
                description: 'Branch or tag used to resolve include: entries. ' \
                  "Omit to use the project's default branch."
              }
            }
          }
        }

        override :tool_aliases
        def self.tool_aliases
          ['ci_linter']
        end

        protected

        def graphql_tool_class
          Mcp::Tools::Pipelines::ValidateCiFileTool
        end

        def perform_v0_1_0(arguments)
          execute_graphql_tool(arguments)
        end

        override :perform_default
        def perform_default(arguments = {})
          perform_v0_1_0(arguments)
        end
      end
    end
  end
end
