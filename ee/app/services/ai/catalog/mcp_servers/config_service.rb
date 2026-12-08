# frozen_string_literal: true

module Ai
  module Catalog
    module McpServers
      class ConfigService
        include AuthHeaders

        def initialize(item_version, current_user, namespace: nil)
          @item_version = item_version
          @current_user = current_user
          @namespace = namespace
        end

        def execute
          return {} unless allowed?

          mcp_servers = ::Ai::Catalog::McpServers::ListService
            .new(item_version, current_user, namespace: namespace).execute
          mcp_servers_users = current_user.ai_catalog_mcp_servers_users.index_by(&:ai_catalog_mcp_server_id)

          mcp_servers.each_with_object({}) do |server, config|
            if server.reserved_server_key?
              Gitlab::AppLogger.warn(
                message: 'Skipped AI Catalog MCP server with a reserved name',
                mcp_server_id: server.id,
                server_key: server.server_key
              )
              next
            end

            server_key = server.server_key.to_sym
            mcp_servers_user = mcp_servers_users[server.id]

            config[server_key] = {
              URL: server.url,
              Headers: build_mcp_server_headers(server, mcp_servers_user)
            }
          end
        end

        private

        attr_reader :item_version, :current_user, :namespace

        def allowed?
          Ability.allowed?(current_user, :read_ai_catalog_mcp_server, item_version.organization)
        end
      end
    end
  end
end
