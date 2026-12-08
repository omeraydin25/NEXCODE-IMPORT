# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Orbit::ContextTool, :clean_gitlab_redis_rate_limiting, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private, reporters: user) }

  let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp?id=7')) }
  let(:context) { Mcp::Tools::RequestContext.new(current_user: user, request: request) }
  let(:context_response) { { version: Analytics::Orbit::ContextService::VERSION, entities: [] } }
  let(:context_service) { instance_double(Analytics::Orbit::ContextService, execute: context_response) }
  let(:formatter) { instance_double(Analytics::Orbit::ContextLlmFormatter, execute: 'orbit_context text') }

  subject(:tool) { described_class.new(context: context) }

  before_all do
    create(:knowledge_graph_enabled_namespace, namespace: group)
  end

  before do
    stub_licensed_features(orbit: true)
    allow(Analytics::Orbit::ContextService).to receive(:new).and_return(context_service)
    allow(Analytics::Orbit::ContextLlmFormatter).to receive(:new).with(context_response).and_return(formatter)
  end

  def execute(args = { 'token' => 'group/project#7' })
    tool.execute(request: request, params: { name: 'get_orbit_context', arguments: args })
  end

  it 'describes a read-only tool in the orbit toolset', :aggregate_failures do
    expect(tool.to_h).to include(name: 'get_orbit_context', inputSchema: described_class::INPUT_SCHEMA)
    expect(tool.toolset).to eq(:orbit)
    expect(tool.annotations).to eq(title: 'Get Orbit context', readOnlyHint: true, idempotentHint: true,
      openWorldHint: false)
  end

  it_behaves_like 'an MCP tool that states no defaults'

  describe '#governed_containers' do
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }

    def containers(token)
      tool.governed_containers({ token: token }.with_indifferent_access).containers
    end

    it 'resolves path tokens to their project or group', :aggregate_failures do
      expect(containers("#{project.full_path}#1")).to eq([project])
      expect(containers("#{project.full_path}!1")).to eq([project])
      expect(containers("#{project.full_path}@main")).to eq([project])
      expect(containers("#{group.full_path}&1")).to eq([group])
    end

    it 'resolves ID tokens to the project of the record' do
      expect(containers("MergeRequest[#{merge_request.id}]")).to eq([project])
    end

    it 'resolves ID tokens of other record types', :aggregate_failures do
      work_item = create(:work_item, project: project)
      epic = create(:epic, group: group)
      pipeline = create(:ci_pipeline, project: project)
      job = create(:ci_build, pipeline: pipeline)

      expect(containers("WorkItem[#{work_item.id}]")).to eq([project])
      expect(containers("Job[#{job.id}]")).to eq([project])
      expect(containers("Pipeline[#{pipeline.id}]")).to eq([project])
      expect(containers("Epic[#{epic.id}]")).to eq([group])
    end

    it 'resolves nothing for an unknown record ID', :aggregate_failures do
      expect(containers("MergeRequest[#{non_existing_record_id}]")).to be_empty
      expect(containers("Epic[#{non_existing_record_id}]")).to be_empty
    end

    it 'resolves nothing for an invalid token' do
      expect(containers('nonsense')).to be_empty
    end
  end

  describe '#execute' do
    it 'runs the context service for the token and returns the LLM format', :aggregate_failures do
      result = execute

      expect(Analytics::Orbit::ContextService).to have_received(:new).with(
        user, 'group/project#7', expand: false, format: :llm, env: request.env, access_token: nil,
        request_context: having_attributes(source_type: Analytics::KnowledgeGraph::SourceType::MCP)
      )
      expect(result).to include(content: [{ type: 'text', text: 'orbit_context text' }], isError: false)
    end

    context 'when the token does not resolve' do
      using RSpec::Parameterized::TableSyntax

      where(:code, :reason) do
        'not_found' | :not_found
        'invalid_token' | :bad_request
        'unsupported_type' | :bad_request
      end

      with_them do
        let(:context_response) do
          { version: Analytics::Orbit::ContextService::VERSION,
            entities: [{ token: 'x', found: false, error: { code: code } }] }
        end

        let(:formatter) { instance_double(Analytics::Orbit::ContextLlmFormatter, execute: "found=false error=#{code}") }

        it 'returns an error with the matching reason', :aggregate_failures do
          result = execute

          expect(result).to include(isError: true, content: [{ type: 'text', text: "found=false error=#{code}" }])
          expect(Mcp::Tools::Base::Response.error_reason(result)).to eq(reason)
        end
      end
    end

    it 'passes expand through' do
      execute({ 'token' => 'group/project#7', 'expand' => true })

      expect(Analytics::Orbit::ContextService).to have_received(:new).with(
        user, 'group/project#7', hash_including(expand: true)
      )
    end

    it 'returns a validation error when the token is missing' do
      expect(execute({}).dig(:content, 0, :text)).to eq('Validation error: token is missing')
    end

    it 'returns an unauthorized error when the user has no Orbit-enabled group', :aggregate_failures do
      Analytics::KnowledgeGraph::EnabledNamespace.delete_all

      result = execute

      expect(Mcp::Tools::Base::Response.error_reason(result)).to eq(:unauthorized)
      expect(Analytics::Orbit::ContextService).not_to have_received(:new)
    end

    it 'returns a rate limit error when the Orbit query limit is reached', :aggregate_failures do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
        .with(request, user, :orbit_query, hash_including(scope: { user: user })).and_return(true)

      expect(execute.dig(:structuredContent, :error, :type)).to eq('rate_limited')
      expect(Analytics::Orbit::ContextService).not_to have_received(:new)
    end
  end
end
