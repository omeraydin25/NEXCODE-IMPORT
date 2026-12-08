# frozen_string_literal: true

module EE
  module API
    module Helpers
      module SuggestionsHelpers
        extend ::Gitlab::Utils::Override
        include McpHelpers

        # @note Call only after the caller is authorized, because the error names the file.
        override :check_suggestion_ai_context_exclusion!
        def check_suggestion_ai_context_exclusion!(suggestion)
          return unless mcp_request? || mcp_tool_dispatch?

          path = suggestion.file_path
          result = ::Ai::FileExclusionService.new(suggestion.note.project).execute([path])
          return unless result.success? && result.payload.any? { |entry| entry[:excluded] }

          forbidden!("File '#{path}' is excluded from AI context by this project's settings, " \
            "so its suggestions cannot be applied through MCP.")
        end

        private

        # @note Catches fine-grained tokens, which `mcp_request?` misses. Only
        #   `Mcp::Tools::Base::ApiTool` sets this key; external requests cannot.
        def mcp_tool_dispatch?
          env[::Mcp::Tools::Base::ApiTool::DISPATCH_ENV_KEY].present?
        end
      end
    end
  end
end
