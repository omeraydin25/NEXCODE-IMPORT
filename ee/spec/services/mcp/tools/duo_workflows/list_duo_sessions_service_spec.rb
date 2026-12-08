# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::DuoWorkflows::ListDuoSessionsService, feature_category: :duo_agent_platform do
  let_it_be(:user) { create(:user) }

  let(:service) { described_class.new(name: 'list_duo_sessions') }

  before do
    service.set_cred(current_user: user)
  end

  describe 'class configuration' do
    it 'registers version 0.1.0' do
      expect(described_class.available_versions).to include('0.1.0')
    end

    it 'documents Chat session exclusion and goal preview truncation', :aggregate_failures do
      description = described_class.version_metadata('0.1.0')[:description]

      expect(description).to include('excluding Duo Chat sessions')
      expect(description).to include('possibly truncated goal preview')
    end

    it 'is registered as an EE GraphQL tool' do
      expect(::EE::Mcp::Tools::Manager::EE_GRAPHQL_TOOLS).to include('list_duo_sessions' => described_class)
    end
  end

  describe 'input schema' do
    it 'uses the canonical workflow status groups and cursor pagination' do
      expect(described_class.version_metadata('0.1.0')[:input_schema]).to eq({
        type: 'object',
        required: [],
        properties: {
          url: {
            type: 'string',
            description: 'GitLab URL of the project to filter sessions by.'
          },
          project_id: {
            type: 'string',
            description: 'Numeric ID or full path of the project to filter sessions by.'
          },
          status_group: {
            type: 'string',
            description: 'Filter by session status group.',
            enum: ::Ai::DuoWorkflows::Workflow::GROUPED_STATUSES.keys.map(&:to_s)
          },
          statuses: {
            type: 'array',
            description: 'Filter by exact session statuses, for example the two approval states a session ' \
              'can be parked on. Cannot be combined with status_group.',
            items: {
              type: 'string',
              enum: ::Ai::DuoWorkflows::Workflow.state_machine.states.map { |state| state.name.to_s }
            },
            maxItems: ::Ai::DuoWorkflows::Workflow.state_machine.states.count
          },
          after: {
            type: 'string',
            description: 'Cursor for forward pagination of sessions. ' \
              'Use pageInfo.endCursor from a previous response.'
          },
          first: {
            type: 'integer',
            description: 'Number of sessions to return after the cursor (forward pagination). ' \
              'Max 100.',
            minimum: 1,
            maximum: 100
          }
        }
      })
    end
  end

  describe '#execute' do
    let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp')) }
    let(:params) { { arguments: {} } }

    it 'delegates to the GraphQL tool with the selected version and arguments' do
      expect(Mcp::Tools::DuoWorkflows::ListDuoSessionsTool).to receive(:new).with(
        current_user: user,
        params: params[:arguments],
        version: '0.1.0',
        access_token: nil,
        request: request
      ).and_call_original

      service.execute(request: request, params: params)
    end

    it 'rejects status group names that do not match the GraphQL enum' do
      result = service.execute(request: request, params: { arguments: { status_group: 'awaiting_approval' } })

      expect(result[:content].first[:text]).to include("Invalid status_group: 'awaiting_approval'")
    end

    it 'rejects status names that do not match the GraphQL enum' do
      result = service.execute(request: request, params: { arguments: { statuses: %w[approval_required] } })

      expect(result[:content].first[:text]).to include("Invalid statuses/0: 'approval_required'")
    end

    it 'rejects more statuses than there are distinct statuses' do
      statuses = Array.new(described_class::STATUSES.size + 1) { 'running' }

      result = service.execute(request: request, params: { arguments: { statuses: statuses } })

      expect(result[:content].first[:text])
        .to include("statuses cannot contain more than #{described_class::STATUSES.size} items")
    end

    it 'rejects status as an unknown argument' do
      result = service.execute(request: request, params: { arguments: { status: 'awaiting_input' } })

      expect(result[:content].first[:text]).to include('status is invalid')
    end

    context 'with sessions started from merge requests and work items' do
      let_it_be(:ai_settings, freeze: false) { create(:namespace_ai_settings, duo_workflow_mcp_enabled: true) }
      let_it_be(:group, freeze: false) { create(:group, ai_settings: ai_settings) }
      let_it_be(:project, freeze: false) { create(:project, group: group, developers: [user]) }

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
        # rubocop:disable RSpec/AnyInstanceOf -- Duo Agent Platform authorization is evaluated by the workflow policy.
        allow_any_instance_of(User).to receive_messages(allowed_to_use?: true)
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
        end
        # rubocop:enable RSpec/AnyInstanceOf
      end

      it_behaves_like 'an MCP tool that avoids N+1 queries' do
        let(:arguments) { {} }

        before_all do
          create_sessions
        end

        def create_additional_records
          create_sessions
        end

        def create_sessions
          create(:duo_workflows_workflow, user: user, project: project,
            merge_request: create(:merge_request, :unique_branches, source_project: project))
          create(:duo_workflows_workflow, user: user, project: project,
            work_item: create(:work_item, project: project))
        end
      end
    end

    context 'when current_user is not set' do
      before do
        service.set_cred(current_user: nil)
      end

      it 'returns an error response' do
        result = service.execute(request: request, params: params)

        expect(result).to include(isError: true)
        expect(result[:content].first[:text]).to include('current_user is not set')
      end
    end
  end
end
