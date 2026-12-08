# frozen_string_literal: true

module API
  module Orbit
    module McpHandlers
      # See: https://modelcontextprotocol.io/specification/2026-07-28/server/discover
      class ServerDiscover < Base
        def invoke
          {
            resultType: 'complete',
            # The `_meta` check reads the CE list on both endpoints, so list the same versions here.
            supportedVersions: ::API::Mcp::Handlers::InitializeRequest::STATELESS_PROTOCOL_VERSIONS,
            capabilities: { tools: { listChanged: false } },
            ttlMs: ::API::Mcp::Handlers::ServerDiscoverRequest::TTL_MS,
            cacheScope: ::API::Mcp::Handlers::ServerDiscoverRequest::CACHE_SCOPE,
            _meta: { ::API::Helpers::Mcp::JsonRpc::SERVER_INFO_META_KEY => InitializeRequest.server_info }
          }
        end
      end
    end
  end
end
