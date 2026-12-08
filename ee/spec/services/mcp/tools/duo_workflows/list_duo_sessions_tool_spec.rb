# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::DuoWorkflows::ListDuoSessionsTool, feature_category: :mcp_server do
  let_it_be(:ai_settings, freeze: false) { create(:namespace_ai_settings, duo_workflow_mcp_enabled: true) }
  let_it_be(:group, freeze: false) { create(:group, ai_settings: ai_settings) }
  let_it_be(:user, freeze: false) { create(:user, developer_of: group) }
  let_it_be(:other_user, freeze: false) { create(:user, developer_of: group) }
  let_it_be(:project, freeze: false) { create(:project, group: group) }
  let_it_be(:other_project, freeze: false) { create(:project, group: group) }

  let(:params) { {} }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(any_args).and_return(true)
    # rubocop:disable RSpec/AnyInstanceOf -- Duo Agent Platform authorization is evaluated by the workflow policy.
    allow_any_instance_of(User).to receive_messages(allowed_to_use?: true)
    allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
      allow(authorizer).to receive(:allowed_to_use_for_resource?).and_return(true)
    end
    # rubocop:enable RSpec/AnyInstanceOf
  end

  describe 'versioning' do
    it 'does not declare an explicit operation name' do
      expect(tool.operation_name).to be_nil
    end
  end

  describe '#governed_containers' do
    it 'governs by nothing when no project is named' do
      expect(tool.governed_containers).to be_empty
    end

    context 'with a project_id' do
      let(:params) { { project_id: project.full_path } }

      it 'governs by the project' do
        expect(tool.governed_containers).to contain_exactly(project)
      end
    end

    context 'with a project url' do
      let(:params) { { url: Gitlab::UrlBuilder.build(project) } }

      it 'governs by the project' do
        expect(tool.governed_containers).to contain_exactly(project)
      end
    end
  end

  describe '#build_variables' do
    let(:excluded_types) { ::Ai::FoundationalChatAgent.only_duo_chat_agent.map(&:workflow_definition) }

    it 'uses the default page size and excludes Duo Chat workflow definitions' do
      expect(tool.build_variables).to eq(
        excludeTypes: excluded_types,
        first: 20
      )
    end

    context 'with a project path' do
      let(:params) { { project_id: project.full_path } }

      it 'resolves the project before passing its path to GraphQL' do
        expect(tool.build_variables).to eq(projectPath: project.full_path, excludeTypes: excluded_types, first: 20)
      end
    end

    context 'with a numeric project ID' do
      let(:params) { { project_id: project.id.to_s } }

      it 'resolves the project before passing its path to GraphQL' do
        expect(tool.build_variables).to eq(projectPath: project.full_path, excludeTypes: excluded_types, first: 20)
      end
    end

    context 'with a project URL' do
      let(:params) { { url: "#{project.web_url}/-/automate/agent-sessions" } }

      it 'resolves the project URL before passing its path to GraphQL' do
        expect(tool.build_variables).to eq(projectPath: project.full_path, excludeTypes: excluded_types, first: 20)
      end
    end

    context 'with status group and cursor filters' do
      let(:params) { { status_group: 'awaiting_input', first: 25, after: 'cursor-1' } }

      it 'uses the GraphQL enum and cursor pagination variables' do
        expect(tool.build_variables).to eq(
          statusGroup: 'AWAITING_INPUT',
          excludeTypes: excluded_types,
          first: 25,
          after: 'cursor-1'
        )
      end
    end

    context 'with exact status filters' do
      let(:params) { { statuses: %w[plan_approval_required tool_call_approval_required] } }

      it 'uses the GraphQL enum names' do
        expect(tool.build_variables).to eq(
          statuses: %w[PLAN_APPROVAL_REQUIRED TOOL_CALL_APPROVAL_REQUIRED],
          excludeTypes: excluded_types,
          first: 20
        )
      end
    end

    context 'when both status filters are provided' do
      let(:params) { { status_group: 'awaiting_input', statuses: %w[plan_approval_required] } }

      it 'rejects the ambiguous request' do
        expect { tool.build_variables }.to raise_error(ArgumentError, /at most one of: status_group or statuses/)
      end
    end

    context 'when both project identifiers are provided' do
      let(:params) { { url: project.web_url, project_id: project.full_path } }

      it 'rejects the ambiguous request' do
        expect { tool.build_variables }.to raise_error(ArgumentError, /Provide at most one of/)
      end
    end
  end

  describe '#execute' do
    it 'excludes Duo Chat sessions and returns other authenticated user sessions in compact MCP shape' do
      workflow = create(:duo_workflows_workflow, user: user, project: project, goal: 'a' * 200)
      namespace_workflow = create(:duo_workflows_workflow, user: user, namespace: group)
      create(:duo_workflows_workflow, :agentic_chat, user: user, namespace: group)
      create(:duo_workflows_workflow, user: other_user, project: project)

      result = tool.execute

      expect(result).to include(
        isError: false,
        structuredContent: {
          'sessions' => contain_exactly(expected_session(workflow), expected_session(namespace_workflow)),
          'pageInfo' => a_hash_including('hasNextPage' => false)
        }
      )
      expect(result[:content]).to eq([{ type: 'text', text: Gitlab::Json.dump(result[:structuredContent]) }])
    end

    it 'filters sessions by project' do
      matching_workflow = create(:duo_workflows_workflow, user: user, project: project)
      create(:duo_workflows_workflow, user: user, project: other_project)

      result = execute_tool(project_id: project.full_path)

      expect(result.dig(:structuredContent, 'sessions')).to contain_exactly(expected_session(matching_workflow))
    end

    it 'includes created interactive CLI and ACP sessions when filtering by status' do
      cli_session = create(:duo_workflows_workflow, :duo_cli, :created, user: user, project: project)
      acp_session = create(:duo_workflows_workflow, :created, user: user, project: project, source_type: :duo_cli_acp)

      result = execute_tool(statuses: ['created'])

      expect(result.dig(:structuredContent, 'sessions')).to contain_exactly(
        expected_session(cli_session), expected_session(acp_session)
      )
    end

    it 'filters sessions by the complete awaiting input status group' do
      input_required = create(:duo_workflows_workflow, user: user, project: project,
        status: status_value(:input_required))
      plan_approval = create(:duo_workflows_workflow, user: user, project: project,
        status: status_value(:plan_approval_required))
      tool_approval = create(:duo_workflows_workflow, user: user, project: project,
        status: status_value(:tool_call_approval_required))
      create(:duo_workflows_workflow, user: user, project: project, status: status_value(:running))

      result = execute_tool(status_group: 'awaiting_input')

      expect(result.dig(:structuredContent, 'sessions')).to contain_exactly(
        expected_session(input_required),
        expected_session(plan_approval),
        expected_session(tool_approval)
      )
    end

    it 'filters sessions down to the approval states inside the awaiting input group' do
      plan_approval = create(:duo_workflows_workflow, user: user, project: project,
        status: status_value(:plan_approval_required))
      tool_approval = create(:duo_workflows_workflow, user: user, project: project,
        status: status_value(:tool_call_approval_required))
      create(:duo_workflows_workflow, user: user, project: project, status: status_value(:input_required))

      result = execute_tool(statuses: %w[plan_approval_required tool_call_approval_required])

      expect(result.dig(:structuredContent, 'sessions')).to contain_exactly(
        expected_session(plan_approval),
        expected_session(tool_approval)
      )
    end

    it 'uses the GraphQL cursor for the next page' do
      workflows = []

      travel_to(Time.zone.parse('2026-08-04 10:00:00 UTC')) do
        workflows << create(:duo_workflows_workflow, user: user, project: project)
      end
      travel_to(Time.zone.parse('2026-08-04 11:00:00 UTC')) do
        workflows << create(:duo_workflows_workflow, user: user, project: project)
      end
      travel_to(Time.zone.parse('2026-08-04 12:00:00 UTC')) do
        workflows << create(:duo_workflows_workflow, user: user, project: project)
      end

      first_page = execute_tool(first: 2)
      second_page = execute_tool(first: 2, after: first_page.dig(:structuredContent, 'pageInfo', 'endCursor'))

      expect(first_page.dig(:structuredContent, 'sessions')).to eq([
        expected_session(workflows[2]),
        expected_session(workflows[1])
      ])
      expect(first_page.dig(:structuredContent, 'pageInfo')).to include('hasNextPage' => true)
      expect(second_page.dig(:structuredContent, 'sessions')).to eq([expected_session(workflows[0])])
      expect(second_page.dig(:structuredContent, 'pageInfo')).to include('hasNextPage' => false)
    end

    describe 'source merge requests and work items' do
      let_it_be(:merge_request) { create(:merge_request, source_project: project) }
      let_it_be(:work_item) { create(:work_item, project: project) }

      it 'returns the merge request or work item each session was started from, and none without one' do
        from_merge_request = create(:duo_workflows_workflow, user: user, project: project,
          merge_request: merge_request)
        from_work_item = create(:duo_workflows_workflow, user: user, project: project, work_item: work_item)
        without_source = create(:duo_workflows_workflow, user: user, project: project)

        sessions = execute_tool({}).dig(:structuredContent, 'sessions')

        expect(sessions).to contain_exactly(
          expected_session(from_merge_request).merge('source_merge_requests' => [source_entry(merge_request)]),
          expected_session(from_work_item).merge('source_work_items' => [source_entry(work_item)]),
          expected_session(without_source)
        )
        expect(sessions.first.keys).not_to include('created_merge_requests', 'created_work_items', 'created_notes')
      end

      it 'leaves out a merge request the user cannot read' do
        private_merge_request = create(:merge_request, source_project: create(:project, :private))
        workflow = create(:duo_workflows_workflow, user: user, project: project,
          merge_request: private_merge_request)

        result = execute_tool({})

        expect(result[:isError]).to be(false)
        expect(result.dig(:structuredContent, 'sessions')).to contain_exactly(expected_session(workflow))
      end
    end

    it 'returns an empty connection when there are no matching sessions' do
      result = execute_tool(status_group: 'failed')

      expect(result).to include(
        isError: false,
        structuredContent: {
          'sessions' => [],
          'pageInfo' => a_hash_including('hasNextPage' => false)
        }
      )
    end

    context 'when the project does not exist' do
      let(:params) { { project_id: non_existing_record_id.to_s } }

      it 'raises before executing GraphQL' do
        expect { tool.execute }.to raise_error(StandardError, /not found or inaccessible/)
      end
    end
  end

  private

  def execute_tool(params)
    described_class.new(current_user: user, params: params, access_token: nil).execute
  end

  def expected_session(workflow)
    {
      'id' => workflow.id,
      'status' => workflow.status_name.to_s,
      'goal' => workflow.goal&.truncate(160),
      'flow' => workflow.workflow_definition,
      'web_url' => workflow.web_url,
      'created_at' => workflow.created_at.iso8601,
      'source_merge_requests' => [],
      'source_work_items' => []
    }
  end

  def source_entry(artifact)
    {
      'id' => artifact.to_global_id.to_s,
      'iid' => artifact.iid,
      'title' => artifact.title,
      'url' => Gitlab::UrlBuilder.build(artifact)
    }
  end

  def status_value(status)
    ::Ai::DuoWorkflows::Workflow.state_machines[:status].states.fetch(status).value
  end
end
