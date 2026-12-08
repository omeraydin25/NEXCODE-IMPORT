# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::ToolCallGate, feature_category: :ai_governance do
  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:actor) { create(:user) }

  let(:organization) { project.organization }
  let(:trigger) { 'ai_agent.before_tool_call' }
  let(:can_ask_user) { true }

  let!(:policy) { create_policy(name: 'No rm -rf', mode: :enforce) }

  let(:tool_call) do
    {
      'harness' => 'duo-agent-platform',
      'session_id' => 'session-1',
      'tool_call_id' => 'toolu_01',
      'tool' => { 'name' => 'run_command', 'facet' => 'command' },
      'command' => { 'raw' => 'rm -rf build' }
    }
  end

  subject(:gate) do
    described_class.new(project: project, actor: actor, tool_call: tool_call, can_ask_user: can_ask_user)
  end

  before do
    stub_application_setting(policy_store_experiment_enabled: true)
    stub_licensed_features(security_orchestration_policies: true)
    stub_feature_flags(security_policies_v2: true)
  end

  def create_policy(name:, mode:)
    create(:govern_policy, :without_namespace, organization: organization, trigger_type: trigger, mode: mode,
      name: name, rules: [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => 'package governance' }])
  end

  def result_with(decisions:, verdict: :allow, policies: { policy.id => policy })
    Govern::PolicyEngine::EvaluateService::Result.new(
      verdict: verdict, decisions: decisions, identifier: 'x', error: nil, policies: policies)
  end

  def matched_decision(for_policy: policy, actions: [{ action_type: 'block', message: nil, gating: true }])
    { policy_id: for_policy.id, matched: true, error: nil, actions: actions,
      reasons: [{ message: 'Recursive force delete is blocked', details: { 'rule_index' => 0 } }] }
  end

  def stub_evaluation(result)
    service = instance_double(Govern::PolicyEngine::EvaluateService, execute: result)
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
      .with(hash_including(subject: project, trigger: trigger))
      .and_return(service)
  end

  it 'denies a call an enforce-mode block policy matches, with the authored message' do
    stub_evaluation(result_with(decisions: [
      matched_decision(actions: [{ action_type: 'block', message: 'Recursive force delete is blocked' }])
    ]))

    expect(gate.execute).to have_attributes(decision: 'deny',
      message: 'Recursive force delete is blocked')
  end

  it 'names the policy when the block action has no authored message' do
    stub_evaluation(result_with(decisions: [matched_decision]))

    expect(gate.execute.message).to eq("Blocked by policy 'No rm -rf'")
  end

  it 'asks about a call an enforce-mode ask_user policy matches, with the authored message' do
    stub_evaluation(result_with(decisions: [
      matched_decision(actions: [{ action_type: 'ask_user', message: 'Confirm before deleting the build folder' }])
    ]))

    expect(gate.execute).to have_attributes(decision: 'ask',
      message: 'Confirm before deleting the build folder')
  end

  it 'names the policy when the ask_user action has no authored message' do
    stub_evaluation(result_with(decisions: [matched_decision(actions: [{ action_type: 'ask_user', message: nil }])]))

    expect(gate.execute.message).to eq("Policy 'No rm -rf' asks you to confirm this tool call")
  end

  context 'when the session cannot ask the user' do
    let(:can_ask_user) { false }

    it 'allows a call an ask_user policy matches' do
      stub_evaluation(result_with(decisions: [
        matched_decision(actions: [{ action_type: 'ask_user', message: 'Confirm before deleting the build folder' }])
      ]))

      expect(gate.execute).to have_attributes(decision: 'allow', message: nil)
    end

    it 'still denies a call a block policy matches' do
      stub_evaluation(result_with(decisions: [
        matched_decision(actions: [{ action_type: 'block', message: 'Do not delete the build folder' }])
      ]))

      expect(gate.execute).to have_attributes(decision: 'deny', message: 'Do not delete the build folder')
    end
  end

  context 'when one enforce-mode policy carries both ask_user and block' do
    def both_actions(block_message:)
      [
        { action_type: 'ask_user', message: 'Confirm the delete' },
        { action_type: 'block', message: block_message }
      ]
    end

    it 'denies with the block fallback instead of the ask_user message' do
      stub_evaluation(result_with(decisions: [matched_decision(actions: both_actions(block_message: nil))]))

      expect(gate.execute).to have_attributes(decision: 'deny', message: "Blocked by policy 'No rm -rf'")
    end

    it 'denies with the block message when block has one' do
      stub_evaluation(result_with(decisions: [
        matched_decision(actions: both_actions(block_message: 'Do not delete the build folder'))
      ]))

      expect(gate.execute).to have_attributes(decision: 'deny', message: 'Do not delete the build folder')
    end
  end

  it 'passes the tool call to the engine in the context' do
    stub_evaluation(result_with(decisions: []))

    gate.execute

    expect(Govern::PolicyEngine::EvaluateService).to have_received(:new)
      .with(hash_including(context: hash_including(
        'command' => { 'raw' => 'rm -rf build' },
        'agent' => { 'harness' => 'duo-agent-platform', 'session_id' => 'session-1', 'tool_call_id' => 'toolu_01' }
      )))
  end

  it 'records no policy evaluation per tool call' do
    stub_evaluation(result_with(decisions: []))

    gate.execute

    expect(Govern::PolicyEngine::EvaluateService).to have_received(:new)
      .with(hash_including(record_evaluations: false))
  end

  where(:mode, :action_type) do
    [
      [:warn, 'block'],
      [:audit, 'block'],
      [:warn, 'ask_user'],
      [:audit, 'ask_user']
    ]
  end

  with_them do
    it 'allows a call that only a policy outside enforce mode matches' do
      policy.update!(mode: mode)
      stub_evaluation(result_with(decisions: [matched_decision(actions: [{ action_type: action_type }])]))

      expect(gate.execute).to eq(described_class::PASS)
    end
  end

  it 'allows an enforce-mode match that carries no block or ask_user action' do
    stub_evaluation(result_with(decisions: [matched_decision(actions: [{ action_type: 'log_audit_trail' }])]))

    expect(gate.execute).to eq(described_class::PASS)
  end

  it 'allows a call no policy matches' do
    stub_evaluation(result_with(decisions: [matched_decision.merge(matched: false)]))

    expect(gate.execute).to eq(described_class::PASS)
  end

  it 'ignores a matched decision whose policy the result does not include' do
    stub_evaluation(result_with(decisions: [matched_decision], policies: {}))

    expect(gate.execute).to eq(described_class::PASS)
  end

  context 'when several policies match the same call' do
    let!(:ask_policy) { create_policy(name: 'Ask on rm', mode: :enforce) }
    let(:ask_decision) do
      matched_decision(for_policy: ask_policy, actions: [{ action_type: 'ask_user', message: 'Confirm the delete' }])
    end

    it 'denies when one blocks and another asks' do
      stub_evaluation(result_with(
        decisions: [ask_decision, matched_decision],
        policies: { policy.id => policy, ask_policy.id => ask_policy }
      ))

      expect(gate.execute).to have_attributes(decision: 'deny',
        message: "Blocked by policy 'No rm -rf'")
    end

    it 'joins the messages of every policy that decided' do
      other_policy = create_policy(name: 'No force deletes', mode: :enforce)
      stub_evaluation(result_with(
        decisions: [matched_decision, matched_decision(for_policy: other_policy)],
        policies: { policy.id => policy, other_policy.id => other_policy }
      ))

      expect(gate.execute.message).to eq("Blocked by policy 'No rm -rf'; Blocked by policy 'No force deletes'")
    end

    it 'returns every enforcing policy that matched, with the decision each gives' do
      warn_policy = create_policy(name: 'Warn on rm', mode: :warn)
      stub_evaluation(result_with(
        decisions: [ask_decision, matched_decision, matched_decision(for_policy: warn_policy)],
        policies: { policy.id => policy, ask_policy.id => ask_policy, warn_policy.id => warn_policy }
      ))

      expect(gate.execute.matches).to contain_exactly(
        described_class::Match.new(policy: ask_policy, action_type: 'ask_user', decision: 'ask'),
        described_class::Match.new(policy: policy, action_type: 'block', decision: 'deny')
      )
    end

    context 'when the session cannot ask the user' do
      let(:can_ask_user) { false }

      it 'allows the call and still returns the asking policy as an ask' do
        stub_evaluation(result_with(decisions: [ask_decision], policies: { ask_policy.id => ask_policy }))

        expect(gate.execute).to have_attributes(decision: 'allow', matches: contain_exactly(
          described_class::Match.new(policy: ask_policy, action_type: 'ask_user', decision: 'ask')
        ))
      end
    end
  end

  context 'when the engine cannot decide' do
    before do
      stub_evaluation(Govern::PolicyEngine::EvaluateService::Result.new(verdict: :undecidable, error: 'store down'))
    end

    it 'denies the call' do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)

      expect(gate.execute).to eq(described_class::Verdict.new(decision: 'deny',
        message: 'GitLab could not evaluate the tool call policies'))
    end

    it 'allows the call when the fail-open flag is enabled' do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)

      expect(gate.execute).to eq(described_class::PASS)
    end
  end

  context 'when one policy decides and another is undecided' do
    let!(:errored_policy) { create_policy(name: 'Broken rego', mode: :enforce) }
    let(:errored_decision) do
      { policy_id: errored_policy.id, matched: false, error: 'rego_parse_error', actions: [], reasons: [] }
    end

    let(:undecided) do
      described_class::Verdict.new(decision: 'deny', message: 'GitLab could not evaluate the tool call policies')
    end

    def mixed_result(action)
      result_with(
        verdict: :undecidable,
        decisions: [matched_decision(actions: [action]), errored_decision],
        policies: { policy.id => policy, errored_policy.id => errored_policy }
      )
    end

    context 'when the decided policy blocks' do
      before do
        stub_evaluation(mixed_result({ action_type: 'block', message: 'Recursive force delete is blocked' }))
      end

      it 'denies with the authored message when the fail-open flag is disabled' do
        stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)

        expect(gate.execute).to have_attributes(decision: 'deny', message: 'Recursive force delete is blocked')
      end

      it 'denies with the authored message when the fail-open flag is enabled' do
        stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)

        expect(gate.execute).to have_attributes(decision: 'deny', message: 'Recursive force delete is blocked')
      end
    end

    context 'when the decided policy asks' do
      before do
        stub_evaluation(mixed_result({ action_type: 'ask_user', message: 'Confirm the delete' }))
      end

      it 'denies as undecided when the fail-open flag is disabled' do
        stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)

        expect(gate.execute).to eq(undecided)
      end

      it 'asks when the fail-open flag is enabled' do
        stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)

        expect(gate.execute).to have_attributes(decision: 'ask', message: 'Confirm the delete')
      end
    end
  end

  context 'when the command is longer than the cap' do
    let(:max_length) { described_class::MAX_COMMAND_LENGTH }
    let(:too_long) do
      described_class::Verdict.new(decision: 'deny',
        message: 'The command is too long for GitLab to check against tool call policies')
    end

    before do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
    end

    it 'denies the call without evaluating', :aggregate_failures do
      tool_call['command']['raw'] = 'a' * (max_length + 1)

      expect(gate.execute).to eq(too_long)
      expect(Govern::PolicyEngine::EvaluateService).not_to have_received(:new)
    end

    it 'evaluates a command exactly at the cap' do
      tool_call['command']['raw'] = 'a' * max_length
      stub_evaluation(result_with(decisions: [matched_decision]))

      expect(gate.execute).to have_attributes(decision: 'deny', message: "Blocked by policy 'No rm -rf'")
    end

    it 'allows the call when the fail-open flag is enabled' do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)
      tool_call['command']['raw'] = 'a' * (max_length + 1)

      expect(gate.execute).to eq(described_class::PASS)
    end

    it 'allows the call when the policy store experiment is off' do
      stub_feature_flags(security_policies_v2: false)
      tool_call['command']['raw'] = 'a' * (max_length + 1)

      expect(gate.execute).to eq(described_class::PASS)
    end
  end

  context 'when the context cannot be built' do
    let(:undecided) do
      described_class::Verdict.new(decision: 'deny', message: 'GitLab could not evaluate the tool call policies')
    end

    before do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)
      allow(Gitlab::ErrorTracking).to receive(:track_exception)
    end

    it 'denies the call as undecided and tracks the error without evaluating', :aggregate_failures do
      error = KeyError.new('key not found: "tool"')
      allow(Govern::PolicyEngine::ToolCallContext).to receive(:build).and_raise(error)
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new)

      expect(gate.execute).to eq(undecided)
      expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(error, project_id: project.id)
      expect(Govern::PolicyEngine::EvaluateService).not_to have_received(:new)
    end

    it 'allows the call and tracks the error when the fail-open flag is enabled', :aggregate_failures do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)
      error = KeyError.new('key not found: "tool"')
      allow(Govern::PolicyEngine::ToolCallContext).to receive(:build).and_raise(error)

      expect(gate.execute).to eq(described_class::PASS)
      expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(error, project_id: project.id)
    end

    it 'denies a tool call that has no tool as undecided', :aggregate_failures do
      tool_call.delete('tool')

      expect(gate.execute).to eq(undecided)
      expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(an_instance_of(KeyError),
        project_id: project.id)
    end
  end

  context 'with an enforce-mode block policy scoped to a compliance framework' do
    let_it_be(:framework) { create(:compliance_framework, namespace: group) }
    let_it_be(:framed_project) { create(:project, group: group) }

    let(:scope) { { 'compliance_frameworks' => [{ 'id' => framework.id }] } }
    let(:transpiler) { Gitlab::PolicyStore::ScopeTranspiler.new(scope, policy_name: policy.name) }

    before_all do
      create(:compliance_framework_project_setting, project: framed_project,
        compliance_management_framework: framework)
    end

    before do
      policy.update!(policy_scope: scope, scope_rego: transpiler.transpile,
        scope_dimensions: transpiler.scope_dimensions,
        actions: [{ 'type' => 'block', 'value' => { 'message' => 'Recursive force delete is blocked' } }],
        rules: [{ 'type' => 'custom', 'value' => 'package governance', 'rego' => <<~REGO }])
          package governance

          violation contains msg if {
            input.tool.facet == "command"
            msg := "command blocked"
          }
        REGO
    end

    def gate_for(for_project)
      described_class.new(project: for_project, actor: actor, tool_call: tool_call)
    end

    it 'denies a call on a project in the framework' do
      expect(gate_for(framed_project).execute).to have_attributes(decision: 'deny',
        message: 'Recursive force delete is blocked')
    end

    it 'allows a call on a project outside the framework' do
      expect(gate_for(project).execute).to eq(described_class::PASS)
    end
  end

  context 'when the policy store experiment is off' do
    before do
      stub_feature_flags(security_policies_v2: false)
    end

    it 'allows the call without evaluating', :aggregate_failures do
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new)

      expect(gate.execute).to eq(described_class::PASS)
      expect(Govern::PolicyEngine::EvaluateService).not_to have_received(:new)
    end
  end
end
