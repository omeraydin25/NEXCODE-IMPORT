# frozen_string_literal: true

module Ai
  module Catalog
    module McpServers
      # Saves the server itself rather than through CreateService and UpdateService, whose abilities need
      # `Ai::Catalog.mcp_servers_available?`. Admins provision this server without the AI Catalog.
      class ConfigureSlackService < BaseService
        HOMEPAGE_URL = 'https://docs.slack.dev/ai/slack-mcp-server'
        DESCRIPTION = 'Created by the GitLab for Slack app so GitLab Duo can read public Slack channels and ' \
          'threads. To update the client ID and client secret, change them in the GitLab for Slack app ' \
          'settings in the Admin area.'

        def initialize(organization:, current_user:, client_id:)
          super(organization: organization, current_user: current_user)
          @client_id = client_id
        end

        def execute
          return error('Resource is unavailable') unless SlackHelper.server_configurable_by?(current_user)

          mcp_server = ::Ai::Catalog::McpServer.in_organization(organization).find_by_url(SlackHelper::MCP_URL)
          return update(mcp_server) if mcp_server

          create
        end

        private

        attr_reader :client_id

        def create
          mcp_server = ::Ai::Catalog::McpServer.new(
            organization: organization,
            created_by: current_user,
            name: 'Slack',
            url: SlackHelper::MCP_URL,
            transport: :http,
            auth_type: :oauth,
            description: DESCRIPTION,
            homepage_url: HOMEPAGE_URL,
            oauth_client_id: client_id
          )

          save(mcp_server, 'create_ai_catalog_mcp_server')
        end

        def update(mcp_server)
          mcp_server.oauth_client_id = client_id
          return success(mcp_server: mcp_server) unless mcp_server.changed?

          save(mcp_server, 'update_ai_catalog_mcp_server')
        end

        def save(mcp_server, event_type)
          return error(mcp_server.errors.full_messages) unless mcp_server.save

          send_audit_events(event_type, mcp_server)
          success(mcp_server: mcp_server)
        end
      end
    end
  end
end
