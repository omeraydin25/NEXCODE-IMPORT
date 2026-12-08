# frozen_string_literal: true

module API
  module Orbit
    module McpHandlers
      class ListTools < Base
        def invoke
          tools = catalog_tools + wrapper_tools

          { tools: tools }
        end

        private

        def catalog_tools
          commands = ::Mcp::Tools::Orbit::CommandCatalog.commands(current_user)
          commands = commands.reject { |command| ToolCatalog::COMMAND_TOOL_NAMES.include?(command[:name]) }
          commands.map do |command|
            ::Mcp::Tools::Orbit::CommandTool.new(command: command, context: nil).to_h.merge(trusted: true)
          end
        rescue ::Analytics::KnowledgeGraph::GrpcClient::ConnectionError,
          ::Analytics::KnowledgeGraph::GrpcClient::AuthorizationError => e
          log_error('catalog', e)
          []
        end

        def wrapper_tools
          tools = grpc_client.list_tools(user: current_user, request_context: request_context)
          tools.select { |tool| ToolCatalog::COMMAND_TOOL_NAMES.include?(tool[:name]) }.map do |tool|
            {
              name: tool[:name],
              description: tool[:description],
              inputSchema: tool[:parameters],
              trusted: ToolCatalog.trusted_tool?(tool[:name])
            }
          end
        rescue ::Analytics::KnowledgeGraph::GrpcClient::ConnectionError => e
          log_error('wrapper', e)
          []
        end

        def log_error(source, error)
          ::Gitlab::KnowledgeGraph::Logger.build.error(
            message: "list_tools #{source} error", error: error.message
          )
        end
      end
    end
  end
end
