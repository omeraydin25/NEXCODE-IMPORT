# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::EvaluateService, feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:actor) { create(:user) }

  let(:organization) { project.organization }
  let(:policy) do
    create(:govern_policy, :without_namespace, organization: organization,
      trigger_type: trigger, mode: :enforce)
  end

  let(:engine) { instance_double(Gitlab::Glaz::GovernPolicyEngine) }
  let(:identifier) { SecureRandom.uuid }
  let(:trigger) { 'project.after_create' }

  subject(:service) { described_class.new(subject: project, actor: actor, trigger: trigger) }

  before do
    allow(Gitlab::Glaz).to receive(:govern_policy_engine).and_return(engine)
    allow(engine).to receive(:evaluate).and_return(response)
  end

  def decision(overrides = {})
    {
      policy_id: policy.id,
      matched: true,
      actions: [{ action_type: 'set_setting', message: nil, params: { 'notify_owner' => false }, gating: false }],
      reasons: [{ message: 'drift', details: { 'path' => 'project.settings.request_access_enabled',
                                               'expected' => false,
                                               'actual' => true } }],
      error: nil,
      # The engine forwards the stored mode, so the simulated decision must not
      # contradict the policy a context chose.
      mode: policy.mode,
      violation_details: [{ path: 'project.settings.request_access_enabled', expected: false }]
    }.merge(overrides)
  end

  def response_with(decisions:, undecided: [])
    { decisions: decisions, undecided_policy_ids: undecided, identifier: identifier }
  end

  describe 'argument validation' do
    let(:response) { response_with(decisions: []) }

    it 'refuses a trigger outside the persisted vocabulary' do
      expect { described_class.new(subject: project, actor: actor, trigger: 'sometimes') }
        .to raise_error(ArgumentError, /unknown trigger/)
    end

    it 'refuses a missing trigger' do
      expect { described_class.new(subject: project, actor: actor, trigger: nil) }
        .to raise_error(ArgumentError, /unknown trigger/)
    end

    it 'refuses a group subject: the group half left with the three-trigger model' do
      expect { described_class.new(subject: group, actor: actor, trigger: 'project.after_create') }
        .to raise_error(ArgumentError, /subject must be a Project/)
    end
  end

  describe 'the policy set' do
    let(:response) { response_with(decisions: []) }

    it 'hands the active policies of the trigger and organization to the engine, never a credential' do
      policy_set = [{ id: policy.id }]
      allow(Govern::PolicyEngine::PolicySet).to receive(:for).with(project: project, trigger: trigger)
        .and_return(policy_set)

      service.execute

      expect(engine).to have_received(:evaluate) do |**kwargs|
        expect(kwargs).to include(policies: policy_set)
        expect(kwargs).not_to have_key(:store_authorization)
      end
    end

    it 'uses the shared engine, which needs no store configuration' do
      expect(Gitlab::Glaz).to receive(:govern_policy_engine).and_return(engine)

      service.execute
    end

    context 'when more policies are active than one evaluation covers' do
      before do
        allow(Govern::PolicyEngine::PolicySet).to receive(:for)
          .and_raise(Govern::PolicyEngine::PolicySet::TooManyPolicies, 'more than 100 active policies')
      end

      it 'fails closed: undecidable, tracked, nothing evaluated', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Govern::PolicyEngine::PolicySet::TooManyPolicies),
            a_hash_including(subject_id: project.id, trigger: trigger))

        result = service.execute

        expect(result.verdict).to eq(:undecidable)
        expect(result.error).to include('more than 100')
        expect(result.error_kind).to eq(:invalid_input)
        expect(engine).not_to have_received(:evaluate)
      end
    end

    context 'when a policy has no rule program to hand over' do
      before do
        allow(Govern::PolicyEngine::PolicySet).to receive(:for)
          .and_raise(Govern::PolicyEngine::PolicySet::InvalidPolicy, 'policy 1: rule 0 has no compiled rego to merge')
      end

      it 'fails closed rather than evaluating the rest', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)

        result = service.execute

        expect(result.verdict).to eq(:undecidable)
        expect(result.error).to include('no compiled rego')
        expect(result.error_kind).to eq(:invalid_input)
        expect(engine).not_to have_received(:evaluate)
      end
    end

    context 'when the store fails to list the policies' do
      before do
        allow(Gitlab::PolicyStore).to receive(:list).and_raise(Gitlab::PolicyStore::Error, 'store unreachable')
      end

      it 'fails closed as a policy store error, apart from invalid input', :aggregate_failures do
        expect(::Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(Gitlab::PolicyStore::Error), a_hash_including(subject_id: project.id))

        result = service.execute

        expect(result.verdict).to eq(:undecidable)
        expect(result.error).to eq('store unreachable')
        expect(result.error_kind).to eq(:policy_store_error)
        expect(engine).not_to have_received(:evaluate)
      end
    end
  end

  describe 'the trigger pass-through' do
    let(:response) { response_with(decisions: []) }

    it 'evaluates each settings trigger as given, the engine-internal one included', :aggregate_failures do
      ['project.before_settings_update', 'project.after_create', 'project.after_transfer',
        'project.scheduled_settings_drift_check'].each do |trigger|
        described_class.new(subject: project, actor: actor, trigger: trigger).execute

        expect(engine).to have_received(:evaluate)
          .with(hash_including(trigger: trigger))
      end
    end
  end

  context 'when no policy applies' do
    let(:response) { response_with(decisions: []) }

    it 'allows and records nothing', :aggregate_failures do
      result = service.execute

      expect(result.verdict).to eq(:allow)
      expect(result.identifier).to eq(identifier)
      expect(Govern::PolicyEvaluation.count).to eq(0)
    end
  end

  context 'when a policy matches in enforce mode at the create point' do
    let(:response) { response_with(decisions: [decision]) }

    it 'records the evaluation with its violation', :aggregate_failures do
      expect { service.execute }.to change { Govern::PolicyEvaluation.count }.by(1)
        .and change { Govern::PolicyViolation.count }.by(1)

      evaluation = Govern::PolicyEvaluation.last
      expect(evaluation).to have_attributes(
        trigger_type: 'project.after_create', mode: 'enforce', verdict: 'deny', project_id: project.id,
        user_id: actor.id
      )
      expect(evaluation.violations.sole.details).to include(
        'path' => 'project.settings.request_access_enabled', 'expected' => false, 'message' => 'drift'
      )
    end

    it 'dispatches the write half and completes the enforcement on success', :aggregate_failures do
      executor = instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
        execute: { outcome: :converged, note: 'done' })
      allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(executor)

      service.execute

      expect(executor).to have_received(:execute)
      expect(Govern::PolicyEnforcement.sole).to have_attributes(
        govern_policy_id: policy.id, project_id: project.id, state: 'completed'
      )
    end

    it 'updates an existing enforcement row in place', :aggregate_failures do
      enforcement = create(:govern_policy_enforcement, policy: policy, project: project, state: :failed,
        last_evaluated_at: 1.day.ago)
      executor = instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
        execute: { outcome: :converged, note: 'done' })
      allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(executor)

      service.execute

      expect(Govern::PolicyEnforcement.sole).to have_attributes(id: enforcement.id, state: 'completed')
      expect(enforcement.reload.last_evaluated_at).to be_within(1.minute).of(Time.current)
    end

    it 'fails the enforcement when the write does not stick' do
      executor = instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
        execute: { outcome: :converge_ineffective, note: 'cascade' })
      allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(executor)

      service.execute

      expect(Govern::PolicyEnforcement.sole.state).to eq('failed')
    end

    it 'records the evaluation but leaves the enforcement row alone when dispatch_if rejects the decision',
      :aggregate_failures do
      enforcement = create(:govern_policy_enforcement, policy: policy, project: project, state: :failed,
        last_evaluated_at: 1.day.ago)
      expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).not_to receive(:new)

      expect do
        described_class.new(subject: project, actor: actor, trigger: 'project.after_create',
          dispatch_if: ->(_decision, _policy) { false }).execute
      end.to change { Govern::PolicyEvaluation.count }.by(1)
        .and not_change { enforcement.reload.attributes }
    end

    context 'with an action type the catalog does not know' do
      let(:response) do
        response_with(decisions: [decision(actions: [
          { action_type: 'require_approval', message: nil, params: {}, gating: false }
        ])])
      end

      it 'records the decision and reports the action as unhandled' do
        allow(Gitlab::AppJsonLogger).to receive(:info)

        expect { service.execute }.to change { Govern::PolicyEvaluation.count }.by(1)

        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(a_hash_including(event: 'govern_unhandled_action', action_type: 'require_approval'))
        expect(Govern::PolicyEnforcement.sole.state).to eq('active')
      end
    end

    context 'when firing on the transfer trigger' do
      let(:trigger) { 'project.after_transfer' }

      it 'dispatches the write half and records the transferred trigger', :aggregate_failures do
        executor = instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
          execute: { outcome: :converged, note: 'done' })
        allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(executor)

        service.execute

        expect(executor).to have_received(:execute)
        expect(Govern::PolicyEvaluation.sole.trigger_type).to eq('project.after_transfer')
      end
    end
  end

  context 'when a policy complies' do
    let(:response) { response_with(decisions: [decision(matched: false, actions: [], reasons: [])]) }

    it 'records an allow evaluation without violations and completes the enforcement', :aggregate_failures do
      service.execute

      evaluation = Govern::PolicyEvaluation.sole
      expect(evaluation.verdict).to eq('allow')
      expect(evaluation.violations).to be_empty
      expect(Govern::PolicyEnforcement.sole.state).to eq('completed')
    end
  end

  context 'when a decision names a policy the monolith does not know' do
    let(:response) { response_with(decisions: [decision(policy_id: non_existing_record_id)]) }

    it 'records nothing for it and reports it', :aggregate_failures do
      allow(Gitlab::AppJsonLogger).to receive(:info)

      service.execute

      expect(Govern::PolicyEvaluation.count).to eq(0)
      expect(Gitlab::AppJsonLogger).to have_received(:info)
        .with(a_hash_including(event: 'govern_unknown_policy'))
    end

    context 'when the response also decides a known policy' do
      let(:response) { response_with(decisions: [decision(policy_id: non_existing_record_id), decision]) }

      it 'still records and enforces the known one', :aggregate_failures do
        service.execute

        expect(Govern::PolicyEvaluation.sole.govern_policy_id).to eq(policy.id)
        expect(Govern::PolicyEnforcement.sole.govern_policy_id).to eq(policy.id)
      end
    end
  end

  context 'when the engine forwards the policy facts on the decision' do
    let(:policy) do
      create(:govern_policy, :without_namespace, organization: organization, trigger_type: trigger, mode: :enforce,
        actions: [{ 'type' => 'block' }],
        violation_details: [{ 'path' => 'project.settings.request_access_enabled', 'expected' => false }])
    end

    let(:response) do
      response_with(decisions: [decision(name: 'Forwarded', mode: 'audit', version: 3, namespace_id: nil,
        violation_details: [{ path: 'project.settings.squash_option', expected: 'never' }],
        configured_action_types: ['log_audit_trail'])])
    end

    it 'prefers them over the stored policy', :aggregate_failures do
      result = service.execute

      expect(result.policies[policy.id]).to have_attributes(name: 'Forwarded', mode: 'audit', version: 3,
        violation_details: [{ 'path' => 'project.settings.squash_option', 'expected' => 'never' }],
        action_types: ['log_audit_trail'])
      expect(Govern::PolicyEvaluation.sole).to have_attributes(policy_version: 3, mode: 'audit')
    end

    context 'when the decision carries neither violation details nor action types' do
      let(:response) { response_with(decisions: [decision.except(:violation_details, :configured_action_types)]) }

      it 'takes both from the stored policy' do
        result = service.execute

        expect(result.policies[policy.id]).to have_attributes(
          violation_details: [{ 'path' => 'project.settings.request_access_enabled', 'expected' => false }],
          action_types: ['block'])
      end
    end

    context 'when the policy belongs to another organization' do
      let(:policy) do
        create(:govern_policy, :without_namespace, organization: create(:organization),
          trigger_type: 'project.after_create', mode: :enforce)
      end

      it 'acts on nothing for it', :aggregate_failures do
        expect(Govern::PolicyEngine::LogAuditTrailExecutor).not_to receive(:new)

        result = service.execute

        expect(result.policies).to be_empty
        expect(Govern::PolicyEvaluation.count).to eq(0)
      end
    end
  end

  context 'when the policies come from the set handed to the engine' do
    let(:response) { response_with(decisions: [decision]) }

    it 'reads the Store once and takes the version from that read', :aggregate_failures do
      allow(Gitlab::PolicyStore).to receive(:list).and_call_original

      result = service.execute

      expect(Gitlab::PolicyStore).to have_received(:list).once
      expect(result.policies[policy.id]).to have_attributes(version: policy.version, namespace_id: nil)
    end
  end

  context 'when the policy is deleted after the engine answered' do
    let(:response) { response_with(decisions: [decision(actions: [])]) }

    before do
      allow(engine).to receive(:evaluate) do
        policy.destroy!
        response
      end
    end

    it 'skips it like an unknown policy', :aggregate_failures do
      allow(Gitlab::AppJsonLogger).to receive(:info)

      expect { service.execute }.not_to raise_error

      expect(Gitlab::AppJsonLogger).to have_received(:info)
        .with(a_hash_including(event: 'govern_unknown_policy', policy_id: policy.id))
    end
  end

  context 'when recording fails for a policy that still exists' do
    let(:response) { response_with(decisions: [decision(actions: [])]) }

    [ActiveRecord::InvalidForeignKey, Gitlab::PolicyStore::ValidationError].each do |error|
      it "raises #{error}" do
        allow(Gitlab::PolicyStore).to receive(:record_evaluation).and_raise(error)

        expect { service.execute }.to raise_error(error)
      end
    end
  end

  context 'when a policy matches on a gate trigger' do
    let(:trigger) { 'project.before_settings_update' }
    let(:policy) do
      create(:govern_policy, :without_namespace, organization: organization,
        trigger_type: 'project.before_settings_update', mode: :enforce)
    end

    # Nothing stops a saved policy from pairing set_setting with a gate
    # trigger yet, so the processor itself must keep a proposal run read-only.
    let(:response) do
      response_with(decisions: [decision(actions: [
        { action_type: 'log_audit_trail', message: nil, params: {}, gating: false },
        { action_type: 'set_setting', message: nil, params: {}, gating: false }
      ])])
    end

    it 'records the proposal evaluation but tracks no enforcement and dispatches no write', :aggregate_failures do
      expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).not_to receive(:new)

      result = service.execute

      expect(Govern::PolicyEvaluation.sole.trigger_type).to eq('project.before_settings_update')
      expect(Govern::PolicyEnforcement.count).to eq(0)
      expect(result.policies[policy.id]).to have_attributes(id: policy.id, name: policy.name, mode: 'enforce')
    end
  end

  context 'when the caller records no evaluations' do
    let(:trigger) { 'ai_agent.before_tool_call' }
    let(:policy) do
      create(:govern_policy, :without_namespace, organization: organization,
        trigger_type: 'ai_agent.before_tool_call', mode: :enforce)
    end

    let(:response) do
      response_with(decisions: [decision(actions: [
        { action_type: 'block', message: 'No force deletes', params: {}, gating: true }
      ])])
    end

    subject(:service) do
      described_class.new(subject: project, actor: actor, trigger: trigger, record_evaluations: false)
    end

    it 'returns the decision without writing an evaluation', :aggregate_failures do
      result = service.execute

      expect(result.verdict).to eq(:deny)
      expect(result.policies).to match(policy.id => have_attributes(id: policy.id, mode: 'enforce'))
      expect(Govern::PolicyEvaluation.count).to eq(0)
    end
  end

  context 'when a policy matches on the drift check' do
    let(:trigger) { 'project.scheduled_settings_drift_check' }

    # set_setting fires at the scan point too, so the observe case is a
    # decision that carries no write action at all.
    let(:response) { response_with(decisions: [decision(actions: [])]) }

    it 'observes without a set_setting action: records only, dispatches no write', :aggregate_failures do
      expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).not_to receive(:new)

      service.execute

      expect(Govern::PolicyEvaluation.sole.trigger_type).to eq('project.scheduled_settings_drift_check')
      expect(Govern::PolicyEnforcement.sole.state).to eq('active')
    end

    context 'with a set_setting action' do
      let(:response) do
        response_with(decisions: [decision(actions: [
          { action_type: 'set_setting', message: nil, params: {}, gating: false }
        ])])
      end

      it 'dispatches the write and completes the enforcement (drift correction)', :aggregate_failures do
        executor = instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
          execute: { outcome: :converged, note: 'done' })
        allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(executor)

        service.execute

        expect(executor).to have_received(:execute)
        expect(Govern::PolicyEnforcement.sole.state).to eq('completed')
      end

      it 'does not dispatch for a decision dispatch_if rejects' do
        expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).not_to receive(:new)

        described_class.new(subject: project, actor: actor, trigger: trigger,
          dispatch_if: ->(_decision, _policy) { false }).execute
      end
    end
  end

  context 'when two enforce policies demand different values for one setting' do
    def details_for(expected, setting: 'request_access_enabled')
      [{ path: "project.settings.#{setting}", expected: expected }]
    end

    let(:other_policy) do
      create(:govern_policy, :without_namespace, organization: organization,
        trigger_type: trigger, mode: :enforce)
    end

    let(:details) { details_for(false) }
    let(:other_details) { details_for(true) }

    # Opposite boolean demands never match together: the project complies with one of them,
    # and the engine emits no actions for that unmatched decision. Each decision forwards its
    # policy's declared details, as the engine does.
    let(:response) do
      response_with(decisions: [
        decision(violation_details: details),
        decision(policy_id: other_policy.id, matched: false, actions: [], reasons: [], mode: other_policy.mode,
          violation_details: other_details)
      ])
    end

    before do
      policy.update!(actions: [{ 'type' => 'set_setting' }], violation_details: details)
      other_policy.update!(actions: [{ 'type' => 'set_setting' }], violation_details: other_details)
    end

    shared_examples 'reports no conflict' do
      it 'does not log a conflict' do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_call_original

        service.execute

        expect(Gitlab::AppJsonLogger).not_to have_received(:info)
          .with(a_hash_including(event: 'govern_policy_conflict'))
      end
    end

    it 'reports the conflict to the matched executor and writes nothing, so the policies cannot undo each other',
      :aggregate_failures do
      allow(Gitlab::AppJsonLogger).to receive(:info)
      allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_call_original

      expect { service.execute }.not_to change { Project.find(project.id).request_access_enabled }

      expect(Gitlab::AppJsonLogger).to have_received(:info).with(a_hash_including(
        event: 'govern_policy_conflict',
        conflicts: match_array([
          { setting: 'request_access_enabled', policy_id: policy.id, expected: 'false' },
          { setting: 'request_access_enabled', policy_id: other_policy.id, expected: 'true' }
        ])
      ))
      expect(Gitlab::AppJsonLogger).to have_received(:info).with(a_hash_including(
        event: 'govern_action_dispatched', policy_id: policy.id, outcome: :converge_conflict
      ))
      expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to have_received(:new)
        .with(hash_including(params: { conflicted_settings: ['request_access_enabled'] })).once
    end

    it 'audits the conflict once for each conflicting policy, the compliant one included' do
      audited = []
      allow(::Gitlab::Audit::Auditor).to receive(:audit) do |context|
        next unless context[:name] == Govern::PolicyEngine::ConflictAuditService::EVENT_NAME

        audited << context[:additional_details][:govern_policy_id]
      end

      service.execute

      expect(audited).to contain_exactly(policy.id, other_policy.id)
    end

    context 'when dispatch_if admits only some policies' do
      let!(:saved_policy) do
        create(:govern_policy, :without_namespace, organization: organization,
          trigger_type: 'project.after_create', mode: :enforce)
      end

      let(:response) do
        response_with(decisions: [
          decision(violation_details: details_for(false)),
          decision(policy_id: other_policy.id, matched: false, actions: [], reasons: [],
            violation_details: other_details),
          decision(policy_id: saved_policy.id, matched: false, actions: [], reasons: [], violation_details: [])
        ])
      end

      def audited_policy_ids(admitted)
        audited = []
        allow(::Gitlab::Audit::Auditor).to receive(:audit) do |context|
          next unless context[:name] == Govern::PolicyEngine::ConflictAuditService::EVENT_NAME

          audited << context[:additional_details][:govern_policy_id]
        end

        described_class.new(subject: project, actor: actor, trigger: trigger,
          dispatch_if: ->(decision, _policy) { decision[:policy_id] == admitted.id }).execute

        audited
      end

      it 'does not audit a conflict between the policies it leaves out' do
        expect(audited_policy_ids(saved_policy)).to be_empty
      end

      it 'audits every side of a conflict an admitted policy takes part in' do
        expect(audited_policy_ids(policy)).to contain_exactly(policy.id, other_policy.id)
      end
    end

    context 'when the stored rows agree and the decisions forward values that disagree' do
      let(:other_details) { details_for(false) }

      let(:response) do
        response_with(decisions: [
          decision(violation_details: details),
          decision(policy_id: other_policy.id, matched: false, actions: [], reasons: [], mode: other_policy.mode,
            violation_details: details_for(true))
        ])
      end

      it 'conflicts on the values the decisions carry' do
        allow(Gitlab::AppJsonLogger).to receive(:info)

        service.execute

        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(a_hash_including(event: 'govern_policy_conflict'))
      end
    end

    context 'when the stored rows disagree and the decisions forward values that agree' do
      let(:response) do
        response_with(decisions: [
          decision(violation_details: details),
          decision(policy_id: other_policy.id, matched: false, actions: [], reasons: [], mode: other_policy.mode,
            violation_details: details)
        ])
      end

      it_behaves_like 'reports no conflict'
    end

    context 'when the other policy stores no write action' do
      before do
        other_policy.update!(actions: [{ 'type' => 'block' }])
      end

      it_behaves_like 'reports no conflict'
    end

    context 'when a path carries no expected value' do
      let(:other_details) { [{ path: 'project.settings.request_access_enabled' }] }

      it_behaves_like 'reports no conflict'
    end

    context 'when a path is not a project setting' do
      let(:details) { [{ path: 'project.archived', expected: false }] }
      let(:other_details) { [{ path: 'project.archived', expected: true }] }

      it_behaves_like 'reports no conflict'
    end

    context 'when the other policy does not enforce' do
      let(:other_policy) do
        create(:govern_policy, :without_namespace, organization: organization,
          trigger_type: trigger, mode: :warn)
      end

      it_behaves_like 'reports no conflict'
    end

    context 'when numeric demands differ only in type' do
      let(:details) { details_for(1, setting: 'max_artifacts_size') }
      let(:other_details) { details_for(1.0, setting: 'max_artifacts_size') }

      it_behaves_like 'reports no conflict'
    end

    context 'when the two policies agree on the expected value' do
      let(:other_details) { details_for(false) }

      # Agreeing demands match together, so both executors run.
      let(:response) do
        response_with(decisions: [decision, decision(policy_id: other_policy.id)])
      end

      it 'does not conflict, and tells every executor so', :aggregate_failures do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_call_original
        expect(Govern::PolicyEngine::ConflictAuditService).not_to receive(:new)

        service.execute

        expect(Gitlab::AppJsonLogger).not_to have_received(:info)
          .with(a_hash_including(event: 'govern_policy_conflict'))
        expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to have_received(:new)
          .with(hash_including(params: { conflicted_settings: [] })).twice
      end
    end

    context 'when the evaluation runs on a gate trigger' do
      let(:trigger) { 'project.before_settings_update' }

      it 'skips the check, because a gate evaluation writes nothing back', :aggregate_failures do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(
          instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
            execute: { outcome: :converged, note: 'done' })
        )
        expect(Govern::PolicyEngine::ConflictedSettings).not_to receive(:for)
        expect(Govern::PolicyEngine::ConflictAuditService).not_to receive(:new)

        service.execute

        expect(Gitlab::AppJsonLogger).not_to have_received(:info)
          .with(a_hash_including(event: 'govern_policy_conflict'))
      end
    end
  end

  context 'when the matched policy is in audit mode' do
    let(:policy) do
      create(:govern_policy, :without_namespace, organization: organization,
        trigger_type: 'project.after_create', mode: :audit)
    end

    let(:response) { response_with(decisions: [decision]) }

    it 'records but never dispatches state-changing actions, leaving the violation open', :aggregate_failures do
      expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).not_to receive(:new)

      expect { service.execute }.to change { Govern::PolicyEvaluation.count }.by(1)
      expect(Govern::PolicyEnforcement.sole.state).to eq('active')
    end

    context 'with a log_audit_trail action' do
      let(:response) do
        response_with(decisions: [decision(actions: [
          { action_type: 'log_audit_trail', message: nil, params: {}, gating: false }
        ])])
      end

      it 'dispatches the observing action despite audit mode (US2: the trail IS the rollout)', :aggregate_failures do
        executor = instance_double(Govern::PolicyEngine::LogAuditTrailExecutor,
          execute: { outcome: :audit_logged, setting: 'request_access_enabled', note: 'recorded' })
        allow(Govern::PolicyEngine::LogAuditTrailExecutor).to receive(:new).and_return(executor)

        service.execute

        expect(executor).to have_received(:execute)
        expect(Govern::PolicyEnforcement.sole.state).to eq('active')
      end
    end
  end

  context 'when the enforcement write fails' do
    let(:response) { response_with(decisions: [decision]) }

    it 'takes the evaluation down with it, so a retry records one row', :aggregate_failures do
      allow(Govern::PolicyEnforcement).to receive(:upsert).and_raise(ActiveRecord::StatementInvalid)

      expect { service.execute }.to raise_error(ActiveRecord::StatementInvalid)
      expect(Govern::PolicyEvaluation.count).to eq(0)
      expect(Govern::PolicyViolation.count).to eq(0)
    end
  end

  context 'when recording a later decision fails' do
    let_it_be(:failing_policy) do
      create(:govern_policy, :without_namespace, organization: project.organization,
        trigger_type: 'project.after_create', mode: :enforce)
    end

    let(:response) { response_with(decisions: [decision, decision(policy_id: failing_policy.id)]) }

    it 'keeps the earlier decision recorded', :aggregate_failures do
      executor = instance_double(Govern::PolicyEngine::ConvergeProjectSettingExecutor,
        execute: { outcome: :converged, note: 'done' })
      allow(Govern::PolicyEngine::ConvergeProjectSettingExecutor).to receive(:new).and_return(executor)
      allow(Gitlab::PolicyStore).to receive(:record_evaluation).and_call_original
      allow(Gitlab::PolicyStore).to receive(:record_evaluation).with(hash_including(policy_id: failing_policy.id))
        .and_raise(ActiveRecord::QueryCanceled, 'statement timeout')

      expect { service.execute }.to raise_error(ActiveRecord::QueryCanceled)
      expect(Govern::PolicyEvaluation.sole.govern_policy_id).to eq(policy.id)
      expect(Govern::PolicyEnforcement.sole.govern_policy_id).to eq(policy.id)
    end
  end

  context 'when a decision gates' do
    let(:response) do
      response_with(decisions: [decision(actions: [{ action_type: 'block', message: nil, params: {},
                                                     gating: true }])])
    end

    it 'denies' do
      expect(service.execute.verdict).to eq(:deny)
    end
  end

  context 'when a policy is undecided' do
    let(:response) do
      response_with(decisions: [decision(matched: false, actions: [], reasons: [], error: 'rego broke')],
        undecided: [policy.id])
    end

    it 'is undecidable, records deny fail-closed, and fails the enforcement', :aggregate_failures do
      result = service.execute

      expect(result.verdict).to eq(:undecidable)
      expect(Govern::PolicyEvaluation.sole.verdict).to eq('deny')
      expect(Govern::PolicyEnforcement.sole.state).to eq('failed')
    end
  end

  context 'when the engine faults' do
    let(:response) { nil }

    before do
      allow(engine).to receive(:evaluate).and_raise(RuntimeError, 'could not start the policy lookup thread')
    end

    it 'fails closed as an engine runtime error: nothing recorded, nothing dispatched', :aggregate_failures do
      expect(Govern::PolicyEngine::ConvergeProjectSettingExecutor).not_to receive(:new)
      expect(::Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(RuntimeError), a_hash_including(subject_id: project.id, trigger: trigger))

      result = service.execute

      expect(result.verdict).to eq(:undecidable)
      expect(result.error).to include('lookup thread')
      expect(result.error_kind).to eq(:engine_runtime_error)
      expect(Govern::PolicyEvaluation.count).to eq(0)
      expect(Govern::PolicyEnforcement.count).to eq(0)
    end
  end

  context 'when the engine rejects the input' do
    let(:response) { nil }

    before do
      allow(engine).to receive(:evaluate).and_raise(ArgumentError, 'context exceeds 1 MiB')
    end

    it 'fails closed as an engine argument error', :aggregate_failures do
      expect(::Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(ArgumentError), a_hash_including(subject_id: project.id, trigger: trigger))

      result = service.execute

      expect(result.verdict).to eq(:undecidable)
      expect(result.error).to include('1 MiB')
      expect(result.error_kind).to eq(:engine_argument_error)
      expect(Govern::PolicyEvaluation.count).to eq(0)
    end
  end

  context 'when the project context cannot be built' do
    let(:response) { nil }

    before do
      allow(Govern::PolicyEngine::ProjectSettingsContext).to receive(:build).and_raise(RuntimeError, 'no route')
    end

    it 'fails closed as invalid input without calling the engine', :aggregate_failures do
      expect(::Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(RuntimeError), a_hash_including(subject_id: project.id, trigger: trigger))

      result = service.execute

      expect(result.verdict).to eq(:undecidable)
      expect(result.error).to eq('no route')
      expect(result.error_kind).to eq(:invalid_input)
      expect(engine).not_to have_received(:evaluate)
    end
  end

  context 'when the recorder faults' do
    let(:response) { response_with(decisions: [decision]) }

    before do
      allow(Gitlab::PolicyStore).to receive(:record_evaluation)
        .and_raise(Gitlab::PolicyStore::ValidationError, 'verdict is not included in the list')
    end

    # Reporting :undecidable here would say nothing happened, which a
    # partly dispatched evaluation makes untrue.
    it 'propagates rather than reporting an undecidable evaluation' do
      expect { service.execute }
        .to raise_error(Gitlab::PolicyStore::ValidationError, /verdict is not included/)
    end
  end
end
