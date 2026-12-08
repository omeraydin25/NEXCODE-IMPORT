# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::ExternalAgents::ToolCallEvaluations, :clean_gitlab_redis_rate_limiting, feature_category: :ai_governance do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:guest) { create(:user, guest_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }

  let(:path) { "/projects/#{project.id}/ai_agent/tool_call_evaluations" }
  let(:params) do
    {
      harness: 'duo-agent-platform',
      session_id: 'session-1',
      tool: { name: 'run_command', facet: 'command' },
      command: { raw: 'rm -rf build' }
    }
  end

  let(:verdict) do
    Govern::PolicyEngine::ToolCallGate::Verdict.new(decision: 'deny', message: 'Recursive force delete is blocked')
  end

  let(:gate) { instance_double(Govern::PolicyEngine::ToolCallGate, execute: verdict) }

  before do
    allow(Govern::PolicyEngine::ToolCallGate).to receive(:new).and_return(gate)
    allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).and_return(true)
  end

  def post_request(as: user, body: params)
    post api(path, as), params: body, as: :json
  end

  it 'returns the gate verdict', :aggregate_failures do
    post_request

    expect(response).to have_gitlab_http_status(:ok)
    expect(json_response).to eq('decision' => 'deny', 'message' => 'Recursive force delete is blocked')
  end

  it 'passes the declared tool call to the gate with string keys' do
    post_request(body: params.merge(tool_call_id: 'toolu_01'))

    expect(Govern::PolicyEngine::ToolCallGate).to have_received(:new).with(
      project: project,
      actor: user,
      tool_call: {
        'harness' => 'duo-agent-platform',
        'session_id' => 'session-1',
        'tool_call_id' => 'toolu_01',
        'tool' => { 'name' => 'run_command', 'facet' => 'command' },
        'command' => { 'raw' => 'rm -rf build' }
      },
      can_ask_user: true
    )
  end

  it 'tells the gate when the session cannot ask the user' do
    post_request(body: params.merge(can_ask_user: false))

    expect(Govern::PolicyEngine::ToolCallGate).to have_received(:new)
      .with(hash_including(can_ask_user: false))
  end

  it 'passes a file tool call to the gate' do
    file = { 'operation' => 'write', 'path' => 'certs/server.pem' }

    post_request(body: params.except(:command).merge(tool: { name: 'create_commit', facet: 'file' }, file: file))

    expect(response).to have_gitlab_http_status(:ok)
    expect(Govern::PolicyEngine::ToolCallGate).to have_received(:new)
      .with(hash_including(tool_call: hash_including('file' => file)))
  end

  it 'passes an MCP tool call to the gate' do
    mcp = { 'server' => 'github', 'tool' => 'create_issue' }

    post_request(body: params.except(:command).merge(tool: { name: 'mcp_create_issue', facet: 'mcp' }, mcp: mcp))

    expect(response).to have_gitlab_http_status(:ok)
    expect(Govern::PolicyEngine::ToolCallGate).to have_received(:new)
      .with(hash_including(tool_call: hash_including('mcp' => mcp)))
  end

  describe 'recording the matched policies' do
    let(:audit_service) { instance_double(Govern::PolicyEngine::ToolCallAuditEventService, execute: nil) }

    before do
      allow(Govern::PolicyEngine::ToolCallAuditEventService).to receive(:new).and_return(audit_service)
    end

    it 'records the verdict on the session' do
      post_request

      expect(Govern::PolicyEngine::ToolCallAuditEventService).to have_received(:new).with(
        project: project, actor: user, tool_call: hash_including('session_id' => 'session-1'), verdict: verdict
      )
      expect(audit_service).to have_received(:execute)
    end

    context 'when the re-check after the developer approved an ask still asks' do
      let(:verdict) { Govern::PolicyEngine::ToolCallGate::Verdict.new(decision: 'ask', message: 'Confirm the delete') }

      it 'records nothing', :aggregate_failures do
        post_request(body: params.merge(user_approved: true))

        expect(response).to have_gitlab_http_status(:ok)
        expect(Govern::PolicyEngine::ToolCallAuditEventService).not_to have_received(:new)
      end
    end

    it 'records a deny on the re-check after the developer approved an ask' do
      post_request(body: params.merge(user_approved: true))

      expect(audit_service).to have_received(:execute)
    end

    it 'does not pass user_approved to the gate' do
      post_request(body: params.merge(user_approved: true))

      expect(Govern::PolicyEngine::ToolCallGate).to have_received(:new)
        .with(hash_including(tool_call: hash_excluding('user_approved')))
    end
  end

  it 'accepts the other facet without a facet object' do
    post_request(body: params.except(:command).merge(tool: { name: 'web_search', facet: 'other' }))

    expect(response).to have_gitlab_http_status(:ok)
  end

  it 'rejects a facet whose object is missing', :aggregate_failures do
    post_request(body: params.except(:command))

    expect(response).to have_gitlab_http_status(:bad_request)
    expect(json_response['message']).to eq('400 Bad request - command is required when tool facet is command')
  end

  it 'passes a command at the length cap to the gate' do
    raw = 'a' * Govern::PolicyEngine::ToolCallGate::MAX_COMMAND_LENGTH

    post_request(body: params.merge(command: { raw: raw }))

    expect(response).to have_gitlab_http_status(:ok)
    expect(Govern::PolicyEngine::ToolCallGate).to have_received(:new)
      .with(hash_including(tool_call: hash_including('command' => { 'raw' => raw })))
  end

  it 'denies a command over the length cap without evaluating it', :aggregate_failures do
    allow(Govern::PolicyEngine::ToolCallGate).to receive(:new).and_call_original
    allow(Govern::PolicyEngine::ToolCallGate).to receive(:enabled_for?).and_return(true)
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
    stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)
    raw = 'a' * (Govern::PolicyEngine::ToolCallGate::MAX_COMMAND_LENGTH + 1)

    post_request(body: params.merge(command: { raw: raw }))

    expect(response).to have_gitlab_http_status(:ok)
    expect(json_response).to eq(
      'decision' => 'deny',
      'message' => 'The command is too long for GitLab to check against tool call policies'
    )
    expect(Govern::PolicyEngine::EvaluateService).not_to have_received(:new)
  end

  it 'rejects an unknown facet' do
    post_request(body: params.merge(tool: { name: 'run_command', facet: 'shell' }))

    expect(response).to have_gitlab_http_status(:bad_request)
  end

  it 'rejects an unknown file operation' do
    post_request(body: params.except(:command).merge(tool: { name: 'read_file', facet: 'file' },
      file: { operation: 'chmod', path: '/repo/.env' }))

    expect(response).to have_gitlab_http_status(:bad_request)
  end

  it 'returns 401 without authentication' do
    post api(path), params: params, as: :json

    expect(response).to have_gitlab_http_status(:unauthorized)
  end

  where(:role) { %i[guest reporter] }

  with_them do
    it 'returns the gate verdict' do
      post_request(as: public_send(role))

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['decision']).to eq('deny')
    end
  end

  it 'returns 403, not 404, for a project the user cannot see' do
    post_request(as: create(:user))

    expect(response).to have_gitlab_http_status(:forbidden)
  end

  it 'returns 403 for a non-member of a public project' do
    public_project = create(:project, :public, group: group)

    post api("/projects/#{public_project.id}/ai_agent/tool_call_evaluations", create(:user)), params: params, as: :json

    expect(response).to have_gitlab_http_status(:forbidden)
  end

  it 'returns 403, not 404, for a project that does not exist' do
    post api("/projects/#{non_existing_record_id}/ai_agent/tool_call_evaluations", user), params: params, as: :json

    expect(response).to have_gitlab_http_status(:forbidden)
  end

  it 'accepts an ai_workflows OAuth token' do
    token = create(:oauth_access_token, user: user, scopes: [:ai_workflows])

    post api(path, oauth_access_token: token), params: params, as: :json

    expect(response).to have_gitlab_http_status(:ok)
  end

  it 'returns 403 for a read_api personal access token' do
    token = create(:personal_access_token, user: user, scopes: [:read_api])

    post api(path, personal_access_token: token), params: params, as: :json

    expect(response).to have_gitlab_http_status(:forbidden)
  end

  context 'with a composite identity token' do
    let_it_be(:service_account) do
      create(:user, :service_account, guest_of: project, composite_identity_enforced: true)
    end

    def post_as_service_account_for(human)
      token = create(:oauth_access_token, user: service_account, scopes: ['ai_workflows', "user:#{human.id}"])

      post api(path, oauth_access_token: token), params: params, as: :json
    end

    it 'returns the gate verdict when the linked user is a member', :aggregate_failures do
      post_as_service_account_for(guest)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['decision']).to eq('deny')
    end

    it 'returns 403 when the linked user is not a member' do
      post_as_service_account_for(create(:user))

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  context 'with an enforce-mode block policy on the group' do
    before do
      allow(Govern::PolicyEngine::ToolCallGate).to receive(:new).and_call_original
      stub_application_setting(policy_store_experiment_enabled: true)
      stub_licensed_features(security_orchestration_policies: true)
      stub_feature_flags(security_policies_v2: true)
      NamespaceSetting.find(group.id).update!(policy_store_experiment_enabled: true)

      create(:govern_policy, namespace: group, organization: group.organization, mode: :enforce,
        trigger_type: 'ai_agent.before_tool_call', name: 'No rm -rf',
        rules: [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => <<~REGO }],
          package governance

          violation contains msg if {
            contains(input.command.raw, "rm -rf")
            msg := "recursive force delete"
          }
        REGO
        actions: [{ 'type' => 'block', 'value' => { 'message' => 'Recursive force delete is blocked' } }])
    end

    it 'denies the call with the policy message', :aggregate_failures do
      post_request

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to eq('decision' => 'deny', 'message' => 'Recursive force delete is blocked')
    end
  end

  context 'when the Duo Agent Platform is disabled' do
    before do
      allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).and_return(false)
    end

    it 'returns 403' do
      post_request(as: guest)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  context 'when GitLab Duo is disabled for the project' do
    before do
      project.update!(duo_features_enabled: false)
    end

    it 'returns 403' do
      post_request(as: guest)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  context 'when the ai_agent_tool_call_policies feature flag is disabled' do
    before do
      stub_feature_flags(ai_agent_tool_call_policies: false)
    end

    it 'returns 404' do
      post_request

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when the ai_agent_tool_call_policies feature flag is enabled for the project only' do
    before do
      stub_feature_flags(ai_agent_tool_call_policies: project)
    end

    it 'returns 404, because the flag is checked for the root group' do
      post_request

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  context 'when the rate limit is exceeded' do
    before do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_return(true)
      allow(Gitlab::ApplicationRateLimiter).to receive(:period_for)
        .with(:ai_agent_tool_call_evaluation)
        .and_return(60)
    end

    it 'returns 429' do
      post_request

      expect(response).to have_gitlab_http_status(:too_many_requests)
    end
  end

  it_behaves_like 'authorizing granular token permissions', :create_ai_agent_tool_call_evaluation do
    let(:boundary_object) { project }
    let(:request) do
      post api(path, personal_access_token: pat), params: params, as: :json
    end
  end
end
