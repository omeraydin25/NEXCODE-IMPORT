# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::PreviewService, feature_category: :security_policy_management do
  include Govern::FakeGlazEngineHelpers

  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be(:project) { create(:project, :request_access_disabled, group: group) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:sibling_group) { create(:group, organization: project.organization) }
  let_it_be(:organization_owner) { create(:organization_user, :owner, organization: project.organization).user }
  let_it_be(:group_owner) { create(:user, owner_of: group) }

  let(:gate_trigger) { ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_CHANGE_REQUESTED }
  let(:drift_trigger) { ::Gitlab::PolicyStore::Triggers::PROJECT_SETTINGS_DRIFT_CHECKED }
  let(:path) { 'project.settings.request_access_enabled' }
  let(:stored_policies) { {} }
  let(:compiled_rules) { [{ 'type' => 'setting_validation', 'rego' => "violation contains \"v\" if false\n" }] }
  let!(:engine) { stub_govern_glaz_engine }

  subject(:result) { described_class.new(project: project, current_user: current_user).execute }

  before do
    stub_application_setting(policy_store_experiment_enabled: true)
    stub_licensed_features(security_orchestration_policies: true)
    stub_feature_flags(security_policies_v2: true)
    stub_const('Gitlab::PolicyStore::Triggers::ALL',
      ::Gitlab::PolicyStore::Triggers::ALL + [{ id: drift_trigger, name: 'Drift check', kind: 'event' }])

    allow(::Gitlab::PolicyStore).to receive(:list) do |organization_id:, trigger_type:, **|
      items = stored_policies.values.select do |policy|
        policy.organization_id == organization_id && policy.trigger_type == trigger_type
      end
      ::Gitlab::PolicyStore::Page.new(items: items, per_page: items.size, has_next_page: false)
    end
  end

  # @return [Hash] a decision as glaz 2.2.0 returns it, with the policy behind it stored
  # rubocop:disable Metrics/ParameterLists -- one keyword per decision field a spec varies
  def decision(
    id:, mode:, trigger: gate_trigger, expected: true, matched: false, reason_path: path,
    message: nil, error: nil, block: true, details: [{ path: path, expected: expected }.compact],
    stored_details: [], rules: compiled_rules, namespace_id: nil)
    # rubocop:enable Metrics/ParameterLists
    action = block ? { 'type' => 'block', 'value' => {} } : { 'type' => 'log_audit_trail', 'value' => {} }
    stored_policies[id] = ::Gitlab::PolicyStore::Policy.new(
      id: id, organization_id: project.organization_id, namespace_id: namespace_id, name: "Policy #{id}",
      trigger_type: trigger, mode: mode, actions: [action], violation_details: stored_details, rules: rules
    )

    {
      policy_id: id, name: "Policy #{id}", mode: mode, matched: matched, error: error, violation_details: details,
      reasons: matched ? [{ message: 'violation', details: { 'path' => reason_path }.compact }] : [],
      actions: matched && block ? [{ action_type: 'block', message: message, params: {}, gating: true }] : []
    }
  end

  def preview
    result.previews.fetch(path)
  end

  context 'when the policy store experiment is inactive' do
    before do
      stub_application_setting(policy_store_experiment_enabled: false)
    end

    it 'returns an empty result without asking the engine', :aggregate_failures do
      expect(engine).not_to receive(:evaluate_dry_run)

      expect(result.previews).to eq({})
      expect(result.error).to be_nil
    end
  end

  it 'dry-runs each settings trigger once on the policies it fetched, and never evaluates or records',
    :aggregate_failures do
    engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
    allow(engine).to receive(:evaluate_dry_run).and_call_original
    expect(engine).not_to receive(:evaluate)
    expect(Govern::PolicyEngine::DecisionProcessor).not_to receive(:new)

    result

    expect(engine).to have_received(:evaluate_dry_run).once.with(
      trigger: gate_trigger, context: hash_including('trigger' => gate_trigger),
      principal: "users/#{current_user.id}",
      resource: "organizations/#{project.organization_id}/projects/#{project.id}",
      policies: [{
        id: 1, name: 'Policy 1', version: 1, trigger_type: gate_trigger, organization_id: project.organization_id,
        namespace_id: nil, mode: 'enforce', scope_rego: nil, scope_dimensions: nil,
        actions: [{ 'type' => 'block', 'value' => {} }], violation_details: [],
        policy_rego: ::Gitlab::PolicyStore::RuleProgramMerger.new(compiled_rules).merge, rules: compiled_rules
      }]
    )
    expect(engine).to have_received(:evaluate_dry_run).once.with(
      trigger: drift_trigger, context: hash_including('trigger' => drift_trigger),
      principal: "users/#{current_user.id}",
      resource: "organizations/#{project.organization_id}/projects/#{project.id}",
      policies: []
    )
  end

  context 'when a settings trigger is not in the authoring catalogue' do
    before do
      stub_const('Gitlab::PolicyStore::Triggers::ALL',
        ::Gitlab::PolicyStore::Triggers::ALL.reject { |trigger| trigger[:id] == drift_trigger })
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
      allow(engine).to receive(:evaluate_dry_run).and_call_original
    end

    it 'dry-runs only the authorable triggers', :aggregate_failures do
      expect(preview).to have_attributes(state: :locked)
      expect(engine).to have_received(:evaluate_dry_run).once
      expect(engine).to have_received(:evaluate_dry_run).with(hash_including(trigger: gate_trigger))
    end
  end

  describe 'state' do
    using RSpec::Parameterized::TableSyntax

    where(:trigger_name, :mode, :block, :error, :state) do
      :gate_trigger  | 'enforce' | true  | nil    | :locked
      :gate_trigger  | 'enforce' | false | nil    | :monitored
      :drift_trigger | 'enforce' | true  | nil    | :monitored
      :gate_trigger  | 'warn'    | true  | nil    | :warn
      :drift_trigger | 'warn'    | false | nil    | :warn
      :gate_trigger  | 'enforce' | true  | 'boom' | :undecided
      :drift_trigger | 'warn'    | true  | 'boom' | :undecided
    end

    with_them do
      before do
        trigger = public_send(trigger_name)
        engine.dry_run_decisions[trigger] = [decision(id: 1, mode: mode, trigger: trigger, block: block, error: error)]
      end

      it 'follows what the gate enforces for the mode, the trigger kind and the actions' do
        expect(preview).to have_attributes(path: path, state: state, expected: true, actual: false)
      end
    end

    it 'reads a policy the engine lists as undecided without an error as undecided' do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
      engine.dry_run_undecided_ids[gate_trigger] = [1]

      expect(preview.state).to eq(:undecided)
    end

    it 'leaves out audit policies, decided or not' do
      engine.dry_run_decisions[gate_trigger] = [
        decision(id: 1, mode: 'audit', matched: true),
        decision(id: 2, mode: 'audit', error: 'boom')
      ]

      expect(result.error).to be_nil
      expect(result.previews).to eq({})
    end

    it 'reads the mode from the stored policy' do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce').merge(mode: 'audit')]

      expect(preview.state).to eq(:locked)
    end
  end

  describe 'undecided_policy_ids' do
    it 'lists the gate trigger undecided policies in any mode, since the gate then refuses every save' do
      engine.dry_run_decisions[gate_trigger] = [
        decision(id: 1, mode: 'enforce', error: 'boom'),
        decision(id: 2, mode: 'warn'),
        decision(id: 3, mode: 'audit', error: 'boom'),
        decision(id: 4, mode: 'enforce')
      ]
      engine.dry_run_undecided_ids[gate_trigger] = [2]

      expect(result.undecided_policy_ids).to contain_exactly(1, 2, 3)
    end

    it 'leaves out undecided policies of a trigger that gates no save' do
      engine.dry_run_decisions[drift_trigger] =
        [decision(id: 1, mode: 'enforce', trigger: drift_trigger, error: 'boom')]

      expect(result.error).to be_nil
      expect(result.undecided_policy_ids).to eq([])
    end
  end

  describe 'a setting the context carries only when licensed' do
    let(:path) { 'project.settings.secret_push_protection_enabled' }

    before do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
    end

    it 'leaves out a setting the context does not carry' do
      expect(result.error).to be_nil
      expect(result.previews).to eq({})
    end

    context 'when the context carries it' do
      before do
        stub_licensed_features(security_orchestration_policies: true, secret_push_protection: true)
      end

      it 'locks it, as the security settings save runs the gate' do
        expect(preview).to have_attributes(state: :locked, actual: false)
      end
    end
  end

  it 'monitors instead of locking a setting no save can propose' do
    stub_const('Govern::PolicyEngine::ProposedProjectSettings::KEYS',
      Govern::PolicyEngine::ProposedProjectSettings::KEYS - ['request_access_enabled'])
    engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]

    expect(preview.state).to eq(:monitored)
  end

  describe 'violated' do
    using RSpec::Parameterized::TableSyntax

    where(:matched, :reason_path, :violated) do
      false | 'project.settings.request_access_enabled'   | false
      true  | 'project.settings.request_access_enabled'   | true
      true  | 'project.settings.visibility'               | false
      true  | nil                                         | true
      true  | 'project.name'                              | true
      true  | 'project.settings.request_access_enabled.x' | true
    end

    with_them do
      before do
        engine.dry_run_decisions[gate_trigger] =
          [decision(id: 1, mode: 'enforce', matched: matched, reason_path: reason_path)]
      end

      it 'follows the reasons of the engine verdict, reading a non-setting path as pathless' do
        expect(preview.violated).to be(violated)
      end
    end
  end

  describe 'messages' do
    let(:other_path) { 'project.settings.visibility' }

    def violated_decision(**attributes)
      decision(id: 1, mode: 'enforce', matched: true,
        details: [{ path: path, expected: true }, { path: other_path, expected: 'private' }], **attributes)
    end

    it 'shows the block message only on the paths the policy violates', :aggregate_failures do
      engine.dry_run_decisions[gate_trigger] = [violated_decision(message: 'Keep request access on.')]

      expect(preview.messages).to eq(['Keep request access on.'])
      expect(result.previews.fetch(other_path)).to have_attributes(violated: false, messages: [])
    end

    it 'shows no message without an authored block message' do
      engine.dry_run_decisions[gate_trigger] = [violated_decision]

      expect(preview).to have_attributes(violated: true, messages: [])
    end
  end

  context 'with several policies on one path' do
    before do
      engine.dry_run_decisions[gate_trigger] = [
        decision(id: 1, mode: 'warn', expected: false, matched: true, message: 'Warned.'),
        decision(id: 2, mode: 'enforce', expected: true),
        decision(id: 3, mode: 'enforce', expected: true, matched: true, message: 'Locked.')
      ]
      engine.dry_run_decisions[drift_trigger] =
        [decision(id: 4, mode: 'enforce', trigger: drift_trigger, expected: false, matched: true)]
    end

    it 'shows the strongest state with the expected value, verdict and messages of its policies', :aggregate_failures do
      expect(preview).to have_attributes(state: :locked, expected: true, violated: true, messages: ['Locked.'],
        overlapped: false)
      expect(preview.policies.map { |policy| policy.values_at(:id, :state, :expected, :violated) }).to eq(
        [[1, :warn, false, true], [2, :locked, true, false], [3, :locked, true, true], [4, :monitored, false, true]]
      )
    end

    it 'marks the overlap when the policies behind the state require different values' do
      engine.dry_run_decisions[gate_trigger] << decision(id: 5, mode: 'enforce', expected: false)

      expect(preview.overlapped).to be(true)
    end

    it 'ignores a policy that names no compliant value', :aggregate_failures do
      engine.dry_run_decisions[gate_trigger].unshift(decision(id: 5, mode: 'enforce', expected: nil))

      expect(preview).to have_attributes(expected: true, overlapped: false)
    end
  end

  it 'ranks a decided policy above an undecided one and lists only the decided one', :aggregate_failures do
    engine.dry_run_decisions[gate_trigger] = [
      decision(id: 1, mode: 'enforce', expected: false, error: 'boom'),
      decision(id: 2, mode: 'warn', expected: true)
    ]

    expect(preview).to have_attributes(state: :warn, expected: true)
    expect(preview.policies.pluck(:id)).to eq([2])
  end

  it 'leaves out paths that are not project settings' do
    engine.dry_run_decisions[gate_trigger] = [
      decision(id: 1, mode: 'enforce', details: [{ path: 'project.name' }, { path: 'group.settings.x' }])
    ]

    expect(result.error).to be_nil
    expect(result.previews).to eq({})
  end

  it 'adds the paths in the stored row that the forwarded details miss' do
    engine.dry_run_decisions[gate_trigger] =
      [decision(id: 1, mode: 'enforce', details: [], stored_details: [{ path: path, expected: true }])]

    expect(preview).to have_attributes(state: :locked, expected: true)
  end

  it 'leaves out the paths in the stored row when the decision forwards details' do
    other = 'project.settings.squash_option'
    engine.dry_run_decisions[gate_trigger] =
      [decision(id: 1, mode: 'enforce', details: [{ path: other, expected: 'never' }],
        stored_details: [{ path: path, expected: true }])]

    expect(result.previews.keys).to eq([other])
  end

  it 'adds a path a reason names that the forwarded details miss' do
    engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce', matched: true, details: [])]

    expect(preview).to have_attributes(state: :locked, expected: nil, violated: true)
  end

  describe 'policies whose violation details are not derived' do
    using RSpec::Parameterized::TableSyntax

    where(:trigger_name, :mode, :block, :matched, :flagged) do
      :gate_trigger  | 'enforce' | true  | false | true
      :gate_trigger  | 'enforce' | true  | true  | true
      :gate_trigger  | 'enforce' | false | true  | false
      :gate_trigger  | 'warn'    | true  | true  | false
      :drift_trigger | 'enforce' | true  | true  | false
    end

    with_them do
      before do
        trigger = public_send(trigger_name)
        engine.dry_run_decisions[trigger] =
          [decision(id: 1, mode: mode, trigger: trigger, block: block, matched: matched, details: nil,
            stored_details: nil)]
      end

      it 'flags only a policy that can lock a setting' do
        expect(result.error).to be_nil
        expect(result.incomplete_policy_ids).to eq(flagged ? [1] : [])
      end
    end

    it 'flags a policy whose decision forwards empty details' do
      engine.dry_run_decisions[gate_trigger] =
        [decision(id: 1, mode: 'enforce', matched: true, details: [], stored_details: [{ path: path }])]

      expect(result.incomplete_policy_ids).to eq([1])
    end

    it 'does not flag a policy whose decision forwards details its stored row lacks' do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce', stored_details: [])]

      expect(result.incomplete_policy_ids).to be_empty
    end

    it 'logs the flagged policies' do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce', details: nil, stored_details: nil)]
      expect(Gitlab::AppJsonLogger).to receive(:info)
        .with(hash_including(event: 'govern_preview_incomplete', policy_ids: [1]))

      result
    end
  end

  describe 'policy links' do
    let(:web_path) do
      Gitlab::Routing.url_helpers.security_policy_store_policy_organization_path(project.organization, 1)
    end

    before do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
    end

    it 'names the policy without a link for a viewer who cannot read policies' do
      expect(preview.policies).to contain_exactly(
        a_hash_including(id: 1, name: 'Policy 1', mode: 'enforce', expected: true, web_path: nil)
      )
    end

    context 'when the viewer owns the organization' do
      let(:current_user) { organization_owner }

      it 'links the policy' do
        expect(preview.policies.first[:web_path]).to eq(web_path)
      end
    end

    context 'with a policy the project group owns' do
      let(:other_path) { 'project.settings.visibility' }

      before do
        engine.dry_run_decisions[gate_trigger] << decision(id: 2, mode: 'enforce', namespace_id: group.id,
          details: [{ path: other_path, expected: 'private' }])
      end

      context 'when the viewer owns the group' do
        let(:current_user) { group_owner }

        it 'links the group policy to the group page and leaves the organization policy unlinked',
          :aggregate_failures do
          expect(result.previews.fetch(other_path).policies.first[:web_path])
            .to eq(Gitlab::Routing.url_helpers.group_security_policy_store_path(group, 2))
          expect(preview.policies.first[:web_path]).to be_nil
        end
      end
    end
  end

  shared_examples 'an empty preview' do |error_message|
    it 'returns an empty result and reports the fault only to the logs', :aggregate_failures do
      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(error_class), subject_kind: :project, subject_id: project.id)
      expect(Gitlab::AppJsonLogger).to receive(:info)
        .with(hash_including(event: 'govern_preview_error', error_message: error_message))

      expect(result.previews).to eq({})
      expect(result.error).to eq('preview unavailable')
    end
  end

  context 'when the engine faults on one trigger' do
    let(:error_class) { RuntimeError }

    before do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
      allow(engine).to receive(:evaluate_dry_run).and_call_original
      allow(engine).to receive(:evaluate_dry_run).with(hash_including(trigger: drift_trigger))
        .and_raise(RuntimeError, 'store down')
    end

    it_behaves_like 'an empty preview', 'store down'
  end

  context 'when a policy has rules that do not compile' do
    let(:error_class) { Govern::PolicyEngine::PolicySet::InvalidPolicy }

    before do
      engine.dry_run_decisions[gate_trigger] = [
        decision(id: 1, mode: 'enforce'),
        decision(id: 2, mode: 'enforce', rules: [{ 'type' => 'setting_validation' }])
      ]
    end

    it_behaves_like 'an empty preview', 'policy 2: rule 0 has no compiled rego to merge'
  end

  context 'when a policy has no rules to evaluate' do
    let(:error_class) { ArgumentError }

    before do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce', rules: [])]
    end

    it_behaves_like 'an empty preview', 'policy 1 carries no policy_rego'
  end

  context 'when the engine decides a policy it was not given' do
    let(:error_class) { KeyError }

    before do
      engine.dry_run_decisions[gate_trigger] = [decision(id: 1, mode: 'enforce')]
      stored_policies.delete(1)
    end

    it_behaves_like 'an empty preview', 'key not found: 1'
  end

  context 'when the store holds more policies than the engine evaluates' do
    let(:error_class) { Govern::PolicyEngine::PolicySet::TooManyPolicies }

    before do
      allow(::Gitlab::PolicyStore).to receive(:list)
        .and_return(::Gitlab::PolicyStore::Page.new(items: [], per_page: 100, has_next_page: true))
    end

    it_behaves_like 'an empty preview', /\Amore than 100 active project\.before_settings_update policies/
  end

  context 'when the response carries no decisions' do
    let(:error_class) { ArgumentError }

    before do
      allow(engine).to receive(:evaluate_dry_run).and_return({ undecided_policy_ids: [] })
    end

    it_behaves_like 'an empty preview', 'dry run returned no decisions'
  end

  context 'with the real engine and store' do
    include_context 'with policy store helpers'

    # An engine without a store fails any call that does not hand over the policies.
    let(:real_engine) { Gitlab::Glaz::GovernPolicyEngine.new }

    let(:policy) do
      create_policy(
        organization_id: project.organization_id, name: 'Request access', trigger_type: gate_trigger,
        mode: 'enforce', actions: [{ 'type' => 'block', 'value' => { 'message' => 'Keep request access on.' } }],
        rules: [{ 'type' => 'setting_validation',
                  'value' => { 'setting' => 'request_access_enabled', 'value' => true } }]
      )
    end

    let(:audit_policy) do
      {
        trigger_type: gate_trigger, mode: 'audit', actions: [],
        rules: [{ 'type' => 'setting_validation',
                  'value' => { 'setting' => 'request_access_enabled', 'value' => true } }]
      }
    end

    let(:group_policy) do
      create_policy(organization_id: project.organization_id, namespace_id: group.id, name: 'Group', **audit_policy)
    end

    before do
      allow(Gitlab::Glaz).to receive(:govern_policy_engine).and_return(real_engine)
      policy
      group_policy
      create_policy(organization_id: project.organization_id, namespace_id: sibling_group.id, name: 'Sibling',
        **audit_policy)
      create_policy(organization_id: project.organization_id, namespace_id: group.id, name: 'Disabled',
        lifecycle_state: 'disabled', **audit_policy)

      allow(::Gitlab::PolicyStore).to receive(:list).and_call_original
      allow(real_engine).to receive(:evaluate_dry_run).and_call_original
    end

    it 'previews the decision the engine returns for the policies the store holds', :aggregate_failures do
      expect(preview).to have_attributes(state: :locked, expected: true, actual: false, violated: true,
        messages: ['Keep request access on.'], overlapped: false,
        policies: [a_hash_including(id: policy.id, name: 'Request access', mode: 'enforce')])
      expect(real_engine).to have_received(:evaluate_dry_run).with(hash_including(trigger: gate_trigger,
        policies: [hash_including(id: policy.id), hash_including(id: group_policy.id, namespace_id: group.id)]))
    end
  end
end
