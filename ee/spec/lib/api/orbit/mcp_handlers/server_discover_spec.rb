# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Orbit::McpHandlers::ServerDiscover, feature_category: :knowledge_graph do
  let_it_be(:user) { create(:user) }
  let_it_be(:access_token) { create(:oauth_access_token, user: user, scopes: [:mcp_orbit]) }

  describe '#invoke' do
    subject(:result) do
      described_class.new({}, access_token, user,
        request_context: Analytics::KnowledgeGraph::RequestContext.new(
          source_type: Analytics::KnowledgeGraph::SourceType::MCP)).invoke
    end

    it 'returns the discovery result' do
      expect(result).to eq({
        resultType: 'complete',
        supportedVersions: API::Mcp::Handlers::InitializeRequest::STATELESS_PROTOCOL_VERSIONS,
        capabilities: { tools: { listChanged: false } },
        ttlMs: 300_000,
        cacheScope: 'private',
        _meta: {
          'io.modelcontextprotocol/serverInfo' => { name: 'GitLab Orbit MCP Server', version: Gitlab::VERSION }
        }
      })
    end

    it 'returns an Integer ttlMs that is not negative' do
      expect(result[:ttlMs]).to be_an(Integer).and be >= 0
    end
  end
end
