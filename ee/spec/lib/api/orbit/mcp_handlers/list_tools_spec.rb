# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Orbit::McpHandlers::ListTools, feature_category: :knowledge_graph do
  let_it_be(:user) { create(:user) }
  let_it_be(:access_token) { create(:oauth_access_token, user: user, scopes: [:mcp_orbit]) }

  let(:grpc_client) { instance_double(Analytics::KnowledgeGraph::GrpcClient) }
  let(:request_context) do
    Analytics::KnowledgeGraph::RequestContext.new(source_type: Analytics::KnowledgeGraph::SourceType::MCP)
  end

  let(:commands) do
    [
      { name: 'query_graph', description: 'Query the knowledge graph',
        parameters: { 'type' => 'object', 'properties' => { 'query' => { 'type' => 'string' } } } },
      { name: 'get_graph_schema', description: 'Get the graph schema', parameters: { 'type' => 'object' } },
      { name: 'get_response_format', description: 'Get the format', parameters: { 'type' => 'object' } }
    ]
  end

  subject(:handler) do
    described_class.new(
      {},
      access_token,
      user,
      grpc_client: grpc_client,
      request_context: request_context
    )
  end

  before do
    allow(Mcp::Tools::Orbit::CommandCatalog).to receive(:commands).with(user).and_return(commands)
  end

  describe '#invoke' do
    context 'when gRPC returns tools' do
      let(:grpc_tools) do
        [
          {
            name: 'query_graph',
            description: 'Query the knowledge graph',
            parameters: { 'type' => 'object', 'properties' => { 'query' => { 'type' => 'string' } } }
          },
          {
            name: 'list_commands',
            description: 'List Orbit commands',
            parameters: {
              'type' => 'object',
              'properties' => {
                'command_names' => { 'type' => 'array' },
                'format' => { 'type' => 'string', 'enum' => %w[llm raw] }
              }
            }
          },
          {
            name: 'invoke_command',
            description: 'Invoke an Orbit command',
            parameters: { 'type' => 'object', 'properties' => { 'command_name' => { 'type' => 'string' } } }
          },
          {
            name: 'internal_tool',
            description: 'Internal GKG tool',
            parameters: { 'type' => 'object' }
          }
        ]
      end

      before do
        allow(grpc_client).to receive(:list_tools)
          .with(user: user, request_context: request_context)
          .and_return(grpc_tools)
      end

      it 'lists the catalog commands first, then the wrapper tools' do
        result = handler.invoke

        expect(result[:tools].pluck(:name))
          .to eq(%w[query_graph get_graph_schema get_response_format list_commands invoke_command])
      end

      it 'marks every tool as trusted' do
        result = handler.invoke

        expect(result[:tools].pluck(:trusted)).to all(be(true))
      end

      it 'exposes format on list_commands input schema' do
        result = handler.invoke

        list_commands = result[:tools].find { |tool| tool[:name] == 'list_commands' }
        expect(list_commands[:inputSchema]['properties']['format']).to eq({
          'type' => 'string',
          'enum' => %w[llm raw]
        })
      end

      it 'lists catalog commands the same way as the main MCP endpoint, plus trusted' do
        tool = handler.invoke[:tools].first

        expect(tool.except(:trusted)).to eq(
          Mcp::Tools::Orbit::CommandTool.new(command: commands.first, context: nil).to_h
        )
        expect(tool[:annotations]).to include(readOnlyHint: true)
      end

      context 'when the catalog has a command named like a wrapper' do
        let(:commands) { [{ name: 'invoke_command', description: 'From catalog', parameters: {} }] }

        it 'keeps the wrapper entry only' do
          tools = handler.invoke[:tools].select { |tool| tool[:name] == 'invoke_command' }

          expect(tools.pluck(:description)).to eq(['Invoke an Orbit command'])
        end
      end

      context 'when the request comes from the Duo Workflow Service' do
        let(:request_context) do
          Analytics::KnowledgeGraph::RequestContext.new(source_type: Analytics::KnowledgeGraph::SourceType::DWS)
        end

        before do
          allow(grpc_client).to receive(:list_tools).with(user: user, request_context: request_context)
            .and_return(grpc_tools)
        end

        it 'lists the catalog commands and the wrapper tools' do
          expect(handler.invoke[:tools].pluck(:name))
            .to eq(%w[query_graph get_graph_schema get_response_format list_commands invoke_command])
        end
      end

      it 'maps parameters from gRPC to inputSchema in MCP' do
        result = handler.invoke

        result[:tools].each do |tool|
          expect(tool).to have_key(:inputSchema)
          expect(tool).not_to have_key(:parameters)
        end
      end

      it 'maps each tool with name, description, and inputSchema' do
        result = handler.invoke

        tool = result[:tools].find { |t| t[:name] == 'list_commands' }
        expect(tool[:name]).to eq('list_commands')
        expect(tool[:description]).to eq('List Orbit commands')
        expect(tool[:inputSchema]).to eq({
          'type' => 'object',
          'properties' => {
            'command_names' => { 'type' => 'array' },
            'format' => { 'type' => 'string', 'enum' => %w[llm raw] }
          }
        })
      end
    end

    context 'when gRPC raises ConnectionError' do
      before do
        allow(grpc_client).to receive(:list_tools)
          .and_raise(Analytics::KnowledgeGraph::GrpcClient::ConnectionError, 'list_tools failed: connection refused')
      end

      it 'still lists the catalog commands' do
        result = handler.invoke

        expect(result[:tools].pluck(:name)).to eq(%w[query_graph get_graph_schema get_response_format])
      end
    end

    context 'when the catalog raises an error' do
      let(:grpc_tools) { [{ name: 'invoke_command', description: 'Invoke', parameters: { 'type' => 'object' } }] }

      before do
        allow(grpc_client).to receive(:list_tools).and_return(grpc_tools)
        allow(Mcp::Tools::Orbit::CommandCatalog).to receive(:commands)
          .and_raise(Analytics::KnowledgeGraph::GrpcClient::AuthorizationError, 'no header')
      end

      it 'still lists the wrapper tools' do
        expect(handler.invoke[:tools].pluck(:name)).to eq(%w[invoke_command])
      end
    end

    context 'when both sources fail' do
      before do
        allow(grpc_client).to receive(:list_tools)
          .and_raise(Analytics::KnowledgeGraph::GrpcClient::ConnectionError, 'down')
        allow(Mcp::Tools::Orbit::CommandCatalog).to receive(:commands)
          .and_raise(Analytics::KnowledgeGraph::GrpcClient::ConnectionError, 'down')
      end

      it 'returns an empty tools array' do
        expect(handler.invoke[:tools]).to eq([])
      end
    end

    context 'when gRPC returns empty tools list' do
      before do
        allow(grpc_client).to receive(:list_tools)
          .with(user: user, request_context: request_context)
          .and_return([])
      end

      it 'lists only the catalog commands' do
        result = handler.invoke

        expect(result[:tools].pluck(:name)).to eq(%w[query_graph get_graph_schema get_response_format])
      end
    end
  end
end
