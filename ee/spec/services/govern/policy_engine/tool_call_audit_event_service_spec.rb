# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ToolCallAuditEventService, feature_category: :ai_governance do
  let_it_be_with_reload(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project, current_sign_in_ip: '203.0.113.7') }
  let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }
  let_it_be(:block_policy) do
    create(:govern_policy, :without_namespace, organization: project.organization, name: 'No rm -rf',
      trigger_type: 'ai_agent.before_tool_call', mode: :enforce)
  end

  let_it_be(:ask_policy) do
    create(:govern_policy, :without_namespace, organization: project.organization, name: 'Confirm deletes',
      trigger_type: 'ai_agent.before_tool_call', mode: :enforce)
  end

  let(:gate) { Govern::PolicyEngine::ToolCallGate }
  let(:actor) { user }
  let(:tool_call) do
    {
      'harness' => 'duo-agent-platform',
      'session_id' => workflow.id.to_s,
      'tool_call_id' => 'toolu_01',
      'tool' => { 'name' => 'run_command', 'facet' => 'command' },
      'command' => { 'raw' => 'rm -rf build' }
    }
  end

  let(:matches) do
    [
      gate::Match.new(policy: block_policy, action_type: 'block', decision: 'deny'),
      gate::Match.new(policy: ask_policy, action_type: 'ask_user', decision: 'ask')
    ]
  end

  let(:verdict) { gate::Verdict.new(decision: 'deny', message: 'Blocked', matches: matches) }

  subject(:service) { described_class.new(project: project, actor: actor, tool_call: tool_call, verdict: verdict) }

  before do
    project.project_setting.update!(ai_audit_events_storage_enabled: true)
    allow(Ai::DuoWorkflows::ProcessAuditEventsWorker).to receive(:perform_async)
  end

  def enqueued_events
    enqueued = nil
    allow(Ai::DuoWorkflows::ProcessAuditEventsWorker).to receive(:perform_async) { |events| enqueued = events }

    service.execute

    enqueued
  end

  it 'enqueues one event per matched policy on the workflow, with the details glab reports', :aggregate_failures,
    :freeze_time do
    events = enqueued_events

    expect(events.size).to eq(2)
    expect(events.first).to include(
      'event_name' => 'ai_tool_call_policy_matched',
      'author_id' => user.id,
      'project_id' => project.id,
      'workflow_id' => workflow.id,
      'ai_governance_session_id' => nil,
      'ip_address' => '203.0.113.7',
      'created_at' => Time.current.iso8601(6)
    )
    expect(events.pluck('details')).to contain_exactly(
      {
        'agent_name' => 'duo-agent-platform', 'policy_id' => block_policy.id,
        'policy_version' => block_policy.version, 'policy_name' => 'No rm -rf', 'policy_mode' => 'enforce',
        'policy_action' => 'block', 'policy_decision' => 'deny', 'decision' => 'deny', 'tool_name' => 'run_command',
        'target' => 'command', 'tool_call_id' => 'toolu_01', 'ip_address' => '203.0.113.7'
      },
      hash_including('policy_id' => ask_policy.id, 'policy_action' => 'ask_user', 'policy_decision' => 'ask',
        'decision' => 'deny')
    )
  end

  it 'builds events the worker can store' do
    events = enqueued_events.map { |attrs| AuditEvents::AiAuditEvent.new(attrs) }

    expect(events).to all(be_valid)
  end

  it 'gives each event a random UUID' do
    ids = enqueued_events.pluck('cloud_event_id')

    expect(ids).to all(match(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/))
    expect(ids.uniq.size).to eq(ids.size)
  end

  it 'records no command text or file path' do
    tool_call.merge!('tool' => { 'name' => 'read_file', 'facet' => 'file' },
      'file' => { 'operation' => 'read', 'path' => '/repo/.env' }).delete('command')

    details = enqueued_events.first['details']

    expect(details).to include('target' => 'file', 'file_operation' => 'read')
    expect(details.values).not_to include('/repo/.env', 'rm -rf build')
  end

  it 'records the MCP server and tool of an MCP call' do
    tool_call.merge!('tool' => { 'name' => 'mcp__postgres__query', 'facet' => 'mcp' },
      'mcp' => { 'server' => 'postgres', 'tool' => 'query' }).delete('command')

    expect(enqueued_events.first['details']).to include('mcp_server' => 'postgres', 'mcp_tool' => 'query')
  end

  it 'records an ask' do
    verdict = gate::Verdict.new(decision: 'ask', message: 'Confirm', matches: [matches.last])

    described_class.new(project: project, actor: actor, tool_call: tool_call, verdict: verdict).execute

    expect(Ai::DuoWorkflows::ProcessAuditEventsWorker).to have_received(:perform_async)
      .with([hash_including('details' => hash_including('policy_decision' => 'ask', 'decision' => 'ask'))])
  end

  context 'when the current user is a human resolved from a composite identity token', :request_store do
    let_it_be(:service_account) { create(:user, :ai_service_account) }

    before do
      ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, user, context: :authentication)
    end

    it 'attributes the event to the service account and names the human', :aggregate_failures do
      event = enqueued_events.first

      expect(event['author_id']).to eq(service_account.id)
      expect(event['details']).to include('human_author_id' => user.id, 'human_author_username' => user.username)
    end
  end

  context 'when the user has no sign-in IP' do
    before do
      allow(actor).to receive(:current_sign_in_ip).and_return(nil)
    end

    it 'records the event without an IP address', :aggregate_failures do
      events = enqueued_events

      expect(events.size).to eq(2)
      expect(events).to all(include('ip_address' => nil))
      expect(events.pluck('details')).to all(exclude('ip_address'))
    end

    it 'builds events the worker can store' do
      events = enqueued_events.map { |attrs| AuditEvents::AiAuditEvent.new(attrs) }

      expect(events).to all(be_valid)
    end
  end

  shared_examples 'records nothing' do
    it 'enqueues no event' do
      service.execute

      expect(Ai::DuoWorkflows::ProcessAuditEventsWorker).not_to have_received(:perform_async)
    end
  end

  context 'when the verdict is allow' do
    let(:verdict) { gate::PASS }

    it_behaves_like 'records nothing'
  end

  context 'when an ask is allowed because the session cannot ask the user' do
    let(:verdict) { gate::Verdict.new(decision: 'allow', message: nil, matches: [matches.last]) }

    it 'records the asking policy as an ask on an allowed call' do
      service.execute

      expect(Ai::DuoWorkflows::ProcessAuditEventsWorker).to have_received(:perform_async)
        .with([hash_including('details' => hash_including('policy_decision' => 'ask', 'decision' => 'allow'))])
    end
  end

  context 'when the verdict denies because the policies could not be evaluated' do
    let(:verdict) { gate::Verdict.new(decision: 'deny', message: 'GitLab could not evaluate the tool call policies') }

    it_behaves_like 'records nothing'
  end

  context 'when the harness is not Duo Agent Platform' do
    before do
      tool_call['harness'] = 'claude-code'
    end

    it_behaves_like 'records nothing'
  end

  context 'when the session ID is not a workflow ID' do
    before do
      tool_call['session_id'] = 'session-1'
    end

    it_behaves_like 'records nothing'
  end

  context 'when the workflow belongs to another user' do
    let(:actor) { create(:user, developer_of: project) }

    it_behaves_like 'records nothing'
  end

  context 'when the workflow belongs to another project' do
    before do
      tool_call['session_id'] = create(:duo_workflows_workflow, user: user).id.to_s
    end

    it_behaves_like 'records nothing'
  end

  context 'when AI audit events are neither stored nor streamed' do
    before do
      project.project_setting.update!(ai_audit_events_storage_enabled: false)
    end

    it_behaves_like 'records nothing'
  end

  context 'when AI audit events are streamed but not stored' do
    before do
      project.project_setting.update!(ai_audit_events_storage_enabled: false)
      ::Ai::Setting.for_organization(project.organization).update!(ai_audit_events_streaming_enabled: true)
    end

    it 'enqueues one event per matched policy' do
      expect(enqueued_events.size).to eq(2)
    end
  end

  context 'when enqueuing fails' do
    before do
      allow(Ai::DuoWorkflows::ProcessAuditEventsWorker).to receive(:perform_async).and_raise(StandardError, 'boom')
    end

    it 'tracks the error instead of raising it' do
      expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
        .with(instance_of(StandardError), project_id: project.id)

      expect(service.execute).to be_nil
    end
  end
end
