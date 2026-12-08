# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::SettingsChangeGate, feature_category: :security_policy_management do
  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be(:project) { create(:project, :request_access_disabled, group: group) }
  let_it_be(:actor) { create(:user) }

  let(:organization) { project.organization }

  let(:policy) do
    create(:govern_policy, :without_namespace, organization: organization,
      trigger_type: 'project.before_settings_update', mode: :enforce, name: 'Baseline',
      rules: [{ 'type' => 'setting_validation', 'rego' => 'package governance',
                'value' => { 'setting' => 'request_access_enabled', 'value' => false } }])
  end

  let(:params) { { request_access_enabled: '1' } }

  subject(:gate) { described_class.for_project(project: project, actor: actor, params: params) }

  before do
    stub_application_setting(policy_store_experiment_enabled: true)
    stub_licensed_features(security_orchestration_policies: true)
    stub_feature_flags(security_policies_v2: true)
  end

  # @note The policy as the evaluation service hands it over: the decision's facts over the stored row.
  def decided(record, decision = {})
    stored = Gitlab::PolicyStore.list(organization_id: record.organization_id, ids: [record.id]).items.sole

    Govern::PolicyEngine::DecidedPolicy.from_decision(
      decision, source: Govern::PolicyEngine::PolicySet.payload(stored), trigger_type: record.trigger_type)
  end

  def result_with(decisions:, verdict: :allow, policies: nil)
    policies ||= decisions.to_h { |decision| [decision[:policy_id], decided(policy, decision)] }

    Govern::PolicyEngine::EvaluateService::Result.new(
      verdict: verdict, decisions: decisions, identifier: 'x', error: nil, policies: policies)
  end

  def violating_decision(for_policy: policy, settings: ['request_access_enabled'], message: nil)
    {
      policy_id: for_policy.id,
      matched: true,
      error: nil,
      actions: [{ action_type: 'block', message: message, params: {}, gating: false }],
      reasons: settings.map do |setting|
        { message: 'violation', details: { 'path' => "project.settings.#{setting}",
                                           'expected' => false, 'actual' => true } }
      end
    }
  end

  def stub_evaluation(result)
    service = instance_double(Govern::PolicyEngine::EvaluateService, execute: result)
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
      .with(hash_including(subject: project, trigger: 'project.before_settings_update'))
      .and_return(service)
  end

  it 'hands the given policy set to the evaluation' do
    policy_set = instance_double(Govern::PolicyEngine::BatchPolicySet)
    expect(Govern::PolicyEngine::EvaluateService).to receive(:new)
      .with(hash_including(policy_set: policy_set))
      .and_return(instance_double(Govern::PolicyEngine::EvaluateService, execute: result_with(decisions: [])))

    described_class.for_project(project: project, actor: actor, params: params, policy_set: policy_set).execute
  end

  it 'refuses a write that violates an enforce-mode block policy, naming the policy', :aggregate_failures do
    stub_evaluation(result_with(decisions: [violating_decision]))

    verdict = gate.execute

    expect(verdict.refusals.sole).to include(
      policy: have_attributes(id: policy.id), settings: ['request_access_enabled'], authored_message: nil)
    expect(verdict.refusal_message).to eq("The setting request_access_enabled is locked by the policy 'Baseline'.")
  end

  it 'passes a warn-mode policy through, naming the policy', :aggregate_failures do
    policy.update!(mode: :warn)
    stub_evaluation(result_with(decisions: [violating_decision]))

    verdict = gate.execute

    expect(verdict.refusals).to be_empty
    expect(verdict.warnings.sole).to match(
      policy: have_attributes(id: policy.id), settings: ['request_access_enabled'], authored_message: nil,
      would_block: true,
      message: "The change to the setting request_access_enabled would be blocked by the policy 'Baseline' " \
        'if the policy were in enforce mode.')
  end

  it 'leads with the attribution and appends the block action message', :aggregate_failures do
    stub_evaluation(result_with(decisions: [violating_decision(message: 'Keep request access off.')]))

    verdict = gate.execute

    expect(verdict.refusals.sole).to include(authored_message: 'Keep request access off.')
    expect(verdict.refusal_message).to eq(
      "The setting request_access_enabled is locked by the policy 'Baseline'. Keep request access off.")
  end

  it 'terminates an authored message that ends without punctuation', :aggregate_failures do
    stub_evaluation(result_with(decisions: [violating_decision(message: 'Keep request access off')]))

    verdict = gate.execute

    expect(verdict.refusals.sole).to include(authored_message: 'Keep request access off.')
    expect(verdict.refusal_message).to eq(
      "The setting request_access_enabled is locked by the policy 'Baseline'. Keep request access off.")
  end

  it 'pluralizes the attribution when one policy locks several changed settings' do
    stub_evaluation(result_with(decisions: [
      violating_decision(settings: %w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
    ]))

    verdict = described_class.for_project(project: project, actor: actor,
      params: { request_access_enabled: '1', only_allow_merge_if_pipeline_succeeds: '1' }).execute

    expect(verdict.refusal_message).to eq(
      'The settings request_access_enabled and only_allow_merge_if_pipeline_succeeds ' \
        "are locked by the policy 'Baseline'.")
  end

  it 'joins the messages of several refusing policies into consecutive sentences' do
    other = create(:govern_policy, :without_namespace, organization: organization,
      trigger_type: 'project.before_settings_update', mode: :enforce, name: 'Second',
      rules: policy.rules)
    stub_evaluation(result_with(
      decisions: [violating_decision, violating_decision(for_policy: other)],
      policies: { policy.id => policy, other.id => other }))

    expect(gate.execute.refusal_message).to eq(
      "The setting request_access_enabled is locked by the policy 'Baseline'. " \
        "The setting request_access_enabled is locked by the policy 'Second'.")
  end

  context 'with a warn-mode policy' do
    before do
      policy.update!(mode: :warn)
    end

    it 'carries the terminated block action message as the authored message', :aggregate_failures do
      stub_evaluation(result_with(decisions: [violating_decision(message: 'Keep request access off')]))

      verdict = gate.execute

      expect(verdict.warnings.sole).to include(authored_message: 'Keep request access off.', would_block: true)
      expect(verdict.warning_messages.sole).to eq(
        "The change to the setting request_access_enabled would be blocked by the policy 'Baseline' " \
          'if the policy were in enforce mode. Keep request access off.')
    end

    it 'marks a decision without a block action as one that would not block', :aggregate_failures do
      stub_evaluation(result_with(decisions: [violating_decision.merge(actions: [])]))

      verdict = gate.execute

      expect(verdict.warnings.sole).to include(authored_message: nil, would_block: false)
      expect(verdict.warning_messages.sole).to eq(
        "The policy 'Baseline' reports the change to the setting request_access_enabled as a violation.")
    end

    it 'lists every changed setting the policy reports' do
      stub_evaluation(result_with(decisions: [
        violating_decision(settings: %w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
      ]))

      verdict = described_class.for_project(project: project, actor: actor,
        params: { request_access_enabled: '1', only_allow_merge_if_pipeline_succeeds: '1' }).execute

      expect(verdict.warnings.sole[:settings])
        .to contain_exactly('request_access_enabled', 'only_allow_merge_if_pipeline_succeeds')
    end
  end

  it 'ignores a decision that errored' do
    stub_evaluation(result_with(decisions: [violating_decision.merge(error: 'rego failed')]))

    expect(gate.execute.refusals).to be_empty
  end

  it 'does not block a save whose violation concerns a setting the write does not touch' do
    stub_evaluation(result_with(decisions: [violating_decision(settings: ['only_allow_merge_if_pipeline_succeeds'])]))

    expect(gate.execute.refusals).to be_empty
  end

  context 'when a reason names no path' do
    let(:params) { { request_access_enabled: '1', only_allow_merge_if_pipeline_succeeds: '1' } }
    let(:access_detail) { { path: 'project.settings.request_access_enabled', expected: false } }

    def pathless_decision(violation_details: [])
      violating_decision.merge(reasons: [{ message: 'custom rule violated', details: nil }],
        violation_details: violation_details)
    end

    # The decision carries no details, rather than nil, for a policy nobody derived details for.
    context 'when the decision carries no violation details' do
      it 'refuses the whole write', :aggregate_failures do
        stub_evaluation(result_with(decisions: [pathless_decision]))

        verdict = gate.execute

        expect(verdict.refusals.sole[:settings])
          .to match_array(%w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
        expect(verdict.refusal_message).to match(/\AThe settings .+ are locked by the policy 'Baseline'\.\z/)
      end

      it 'logs the policy as one whose violation details are unknown' do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        stub_evaluation(result_with(decisions: [pathless_decision]))

        gate.execute

        expect(Gitlab::AppJsonLogger).to have_received(:info).with(a_hash_including(
          event: 'govern_gate_refused', policies: [policy.id], unknown_violation_details: [policy.id]))
      end

      it 'refuses the whole write whatever details the stored row holds', :aggregate_failures do
        policy.update!(violation_details: [access_detail.stringify_keys])
        allow(Gitlab::AppJsonLogger).to receive(:info)
        stub_evaluation(result_with(decisions: [pathless_decision]))

        verdict = gate.execute

        expect(verdict.refusals.sole).to include(policy: have_attributes(id: policy.id, name: 'Baseline'))
        expect(verdict.refusals.sole[:settings])
          .to match_array(%w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
        expect(Gitlab::AppJsonLogger).to have_received(:info).with(a_hash_including(
          event: 'govern_gate_refused', unknown_violation_details: [policy.id]))
      end

      it 'refuses the whole write when the decision lacks the key and the stored row holds nil' do
        stub_evaluation(result_with(decisions: [pathless_decision.except(:violation_details)]))

        expect(gate.execute.refusals.sole[:settings])
          .to match_array(%w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
      end

      it 'only warns for a warn-mode policy', :aggregate_failures do
        policy.update!(mode: :warn)
        stub_evaluation(result_with(decisions: [pathless_decision]))

        verdict = gate.execute

        expect(verdict.refusals).to be_empty
        expect(verdict.warnings.sole).to include(policy: have_attributes(id: policy.id))
      end
    end

    context 'when the decision carries the violation details' do
      it 'refuses only the settings the policy constrains' do
        stub_evaluation(result_with(decisions: [pathless_decision(violation_details: [access_detail])]))

        expect(gate.execute.refusals.sole[:settings]).to eq(['request_access_enabled'])
      end

      it 'passes when the policy constrains none of the settings the write changes' do
        squash_detail = { path: 'project.settings.squash_option', expected: 'never' }
        stub_evaluation(result_with(decisions: [pathless_decision(violation_details: [squash_detail])]))

        expect(gate.execute.refusals).to be_empty
      end
    end

    context 'when the violation details name no project setting' do
      let(:group_detail) { { path: 'group.settings.request_access_enabled', expected: false } }

      it 'attributes nothing to the write and logs the dropped decision', :aggregate_failures do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        stub_evaluation(result_with(decisions: [pathless_decision(violation_details: [group_detail])]))

        expect(gate.execute.refusals).to be_empty
        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(a_hash_including(event: 'govern_gate_unattributed', policy_id: policy.id))
      end

      it 'does not log the dropped decision of a policy that could not refuse' do
        policy.update!(mode: :warn)
        allow(Gitlab::AppJsonLogger).to receive(:info)
        stub_evaluation(result_with(decisions: [pathless_decision(violation_details: [group_detail])]))

        gate.execute

        expect(Gitlab::AppJsonLogger).not_to have_received(:info)
          .with(a_hash_including(event: 'govern_gate_unattributed'))
      end
    end

    ['project.name', 'project.settings.request_access_enabled.value', '', 'group.settings.foo'].each do |path|
      context "when the reason names the path #{path.inspect}, which is not a project setting" do
        def decision_naming(path, violation_details: [])
          pathless_decision(violation_details: violation_details)
            .merge(reasons: [{ message: 'custom rule violated', details: { 'path' => path } }])
        end

        it 'refuses the whole write when the decision carries no violation details' do
          stub_evaluation(result_with(decisions: [decision_naming(path)]))

          expect(gate.execute.refusals.sole[:settings])
            .to match_array(%w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
        end

        it 'refuses only the settings the policy constrains when the decision carries them' do
          stub_evaluation(result_with(decisions: [decision_naming(path, violation_details: [access_detail])]))

          expect(gate.execute.refusals.sole[:settings]).to eq(['request_access_enabled'])
        end
      end
    end

    it 'falls back to the constrained settings for a matched decision without reasons' do
      stub_evaluation(result_with(decisions: [pathless_decision(violation_details: [access_detail])
        .merge(reasons: [])]))

      expect(gate.execute.refusals.sole[:settings]).to eq(['request_access_enabled'])
    end

    it 'falls back only for the pathless reason when another reason names its setting' do
      decision = violating_decision(settings: ['only_allow_merge_if_pipeline_succeeds'])
      decision[:reasons] << { message: 'custom rule violated', details: nil }
      decision[:violation_details] = [access_detail]
      stub_evaluation(result_with(decisions: [decision]))

      expect(gate.execute.refusals.sole[:settings])
        .to match_array(%w[request_access_enabled only_allow_merge_if_pipeline_succeeds])
    end
  end

  it 'reports an undecidable evaluation as undecided, without refusals', :aggregate_failures do
    stub_evaluation(Govern::PolicyEngine::EvaluateService::Result.new(
      verdict: :undecidable, decisions: [], identifier: nil, error: 'store down', policies: {}))

    verdict = gate.execute

    expect(verdict.refusals).to be_empty
    expect(verdict.refused?).to be(false)
    expect(verdict.undecided?).to be(true)
  end

  it 'keeps the refusals of decided policies when another policy is undecidable', :aggregate_failures do
    stub_evaluation(result_with(decisions: [violating_decision], verdict: :undecidable))

    verdict = gate.execute

    expect(verdict.refusal_message).to eq("The setting request_access_enabled is locked by the policy 'Baseline'.")
    expect(verdict.undecided).to be(true)
  end

  it 'reports an undecided verdict when preparing the evaluation raises, tracking the exception',
    :aggregate_failures do
    allow(Govern::PolicyEngine::ProjectSettingsContext).to receive(:build).and_raise(StandardError, 'boom')
    expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

    expect(Gitlab::ErrorTracking).to receive(:track_exception)
      .with(an_instance_of(StandardError), subject_id: project.id)

    verdict = gate.execute

    expect(verdict.refusals).to be_empty
    expect(verdict.undecided).to be(true)
  end

  context 'when the policy_engine_fail_open_on_undecided_evaluation break-glass flag is enabled' do
    before do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)
    end

    it 'lets an undecidable evaluation through and logs it as failing open', :aggregate_failures do
      stub_evaluation(Govern::PolicyEngine::EvaluateService::Result.new(
        verdict: :undecidable, decisions: [], identifier: nil, error: 'store down', policies: {}))
      allow(Gitlab::AppJsonLogger).to receive(:info)

      verdict = gate.execute

      expect(verdict.undecided?).to be(false)
      expect(verdict.refused?).to be(false)
      expect(Gitlab::AppJsonLogger).to have_received(:info)
        .with(hash_including(event: 'govern_gate_undecided', error_message: 'store down', fail_open: true))
    end

    it 'keeps the refusals of decided policies' do
      stub_evaluation(result_with(decisions: [violating_decision], verdict: :undecidable))

      expect(gate.execute).to have_attributes(refused?: true, undecided?: false)
    end

    it 'lets the write through when preparing the evaluation raises' do
      allow(Govern::PolicyEngine::ProjectSettingsContext).to receive(:build).and_raise(StandardError, 'boom')

      expect(gate.execute.undecided?).to be(false)
    end
  end

  it 'propagates a fault raised once the evaluation has run' do
    service = instance_double(Govern::PolicyEngine::EvaluateService)
    allow(service).to receive(:execute).and_raise(ActiveRecord::StatementInvalid, 'sec db down')
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new).and_return(service)

    expect { gate.execute }.to raise_error(ActiveRecord::StatementInvalid)
  end

  it 'passes without calling the engine when the write re-posts a drifted value unchanged' do
    drifted = create(:project, group: group, request_access_enabled: true)

    expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

    expect(described_class.for_project(project: drifted, actor: actor, params: params).execute.refusals).to be_empty
  end

  it 'ignores a violation on a posted setting whose value does not change' do
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new).and_return(instance_double(
      Govern::PolicyEngine::EvaluateService,
      execute: result_with(decisions: [violating_decision(settings: ['only_allow_merge_if_pipeline_succeeds'])])))

    verdict = described_class.for_project(project: project, actor: actor,
      params: { request_access_enabled: '1', only_allow_merge_if_pipeline_succeeds: '0' }).execute

    expect(verdict.refusals).to be_empty
  end

  it 'dispatches actions only for decisions whose violations touch a changed setting', :aggregate_failures do
    dispatch_if = nil
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new) do |kwargs|
      dispatch_if = kwargs[:dispatch_if]
      instance_double(Govern::PolicyEngine::EvaluateService, execute: result_with(decisions: []))
    end

    gate.execute

    expect(dispatch_if.call(violating_decision, policy)).to be(true)
    expect(dispatch_if.call(violating_decision(settings: ['squash_option']), policy)).to be(false)
    expect(dispatch_if.call(violating_decision.merge(reasons: []), policy)).to be(true)
  end

  it 'passes untouched-governed writes without calling the engine', :aggregate_failures do
    expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

    verdict = described_class.for_project(project: project, actor: actor, params: { name: 'renamed' }).execute

    expect(verdict.refusals).to be_empty
  end

  it 'ignores a decision naming a policy the result does not carry', :aggregate_failures do
    stub_evaluation(result_with(decisions: [violating_decision], policies: {}))

    verdict = gate.execute

    expect(verdict.refusals).to be_empty
    expect(verdict.warnings).to be_empty
  end

  it 'records nothing at the gate for an audit-mode policy', :aggregate_failures do
    policy.update!(mode: :audit)
    stub_evaluation(result_with(decisions: [violating_decision]))

    verdict = gate.execute

    expect(verdict.refusals).to be_empty
    expect(verdict.warnings).to be_empty
  end

  it 'passes when the experiment is disabled', :aggregate_failures do
    stub_application_setting(policy_store_experiment_enabled: false)

    expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

    expect(gate.execute.refusals).to be_empty
  end

  it 'passes when neither the organization nor the group opted in to the experiment' do
    allow(group).to receive(:policy_store_experiment_enabled?).and_return(false)

    expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

    expect(gate.execute.refusals).to be_empty
  end

  it 'passes when the security_policies_v2 feature flag is disabled' do
    stub_feature_flags(security_policies_v2: false)

    expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

    expect(gate.execute.refusals).to be_empty
  end

  it 'overlays the proposed values onto the current context' do
    captured_context = nil
    allow(Govern::PolicyEngine::EvaluateService).to receive(:new) do |kwargs|
      captured_context = kwargs[:context]
      instance_double(Govern::PolicyEngine::EvaluateService, execute: result_with(decisions: []))
    end

    gate.execute

    expect(captured_context.dig('project', 'settings', 'request_access_enabled')).to be(true)
  end

  describe 'integration with Projects::UpdateService' do
    let_it_be_with_refind(:own_project) { create(:project, group: group, request_access_enabled: false) }

    def stub_project_evaluation(result)
      service = instance_double(Govern::PolicyEngine::EvaluateService, execute: result)
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
        .with(hash_including(subject: own_project, trigger: 'project.before_settings_update'))
        .and_return(service)
    end

    it 'turns a refusal into an error result carrying the message', :aggregate_failures do
      stub_project_evaluation(result_with(decisions: [violating_decision]))

      result = Projects::UpdateService.new(own_project, actor, request_access_enabled: true).execute

      expect(result[:status]).to eq(:error)
      expect(result[:message]).to include("locked by the policy 'Baseline'.")
      expect(own_project.errors[:base]).to contain_exactly(result[:message])
      expect(own_project.reload.read_attribute(:request_access_enabled)).to be(false)
    end

    it 'attaches the refusals to the error result so the UI can link the policy', :aggregate_failures do
      stub_project_evaluation(result_with(decisions: [violating_decision(message: 'Keep request access off.')]))

      result = Projects::UpdateService.new(own_project, actor, request_access_enabled: true).execute

      expect(result[:govern_refusals].sole).to include(
        policy: have_attributes(id: policy.id), settings: ['request_access_enabled'],
        authored_message: 'Keep request access off.')
    end

    it 'attaches no refusals to a failure the gate let through', :aggregate_failures do
      stub_project_evaluation(result_with(decisions: []))

      result = Projects::UpdateService.new(own_project, actor,
        request_access_enabled: true, name: 'x' * 300).execute

      expect(result[:status]).to eq(:error)
      expect(result).not_to have_key(:govern_refusals)
    end

    it 'does not evaluate just to decorate a failure raised before the gate ran', :aggregate_failures do
      allow(::Import::Sync::Projects::WritePolicy).to receive(:repository_mirroring_blocked?).and_return(true)
      expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

      result = Projects::UpdateService.new(own_project, actor, mirror: true, request_access_enabled: true).execute

      expect(result[:status]).to eq(:error)
      expect(result).not_to have_key(:govern_refusals)
    end

    it 'refuses before the default branch moves', :aggregate_failures do
      repo_project = create(:project, :repository, group: group, request_access_enabled: false)
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new).and_return(
        instance_double(Govern::PolicyEngine::EvaluateService, execute: result_with(decisions: [violating_decision])))

      expect(repo_project).not_to receive(:change_head)

      result = Projects::UpdateService.new(repo_project, actor,
        request_access_enabled: true, default_branch: 'feature').execute

      expect(result[:status]).to eq(:error)
    end

    it 'fails closed and keeps the stored value when preparing the evaluation raises', :aggregate_failures do
      allow(Govern::PolicyEngine::ProjectSettingsContext).to receive(:build).and_raise(StandardError)

      result = Projects::UpdateService.new(own_project, actor, request_access_enabled: true).execute

      expect(result[:status]).to eq(:error)
      expect(result[:message]).to eq(described_class.undecided_message)
      expect(own_project.reload.read_attribute(:request_access_enabled)).to be(false)
    end

    it 'saves the change when preparing the evaluation raises and the break-glass flag is enabled' do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: true)
      allow(Govern::PolicyEngine::ProjectSettingsContext).to receive(:build).and_raise(StandardError)

      result = Projects::UpdateService.new(own_project, actor, request_access_enabled: true).execute

      expect(result[:status]).to eq(:success)
      expect(own_project.reload.read_attribute(:request_access_enabled)).to be(true)
    end

    it 'attaches the warnings to a successful result so the UI can link the policy', :aggregate_failures do
      policy.update!(mode: :warn)
      stub_project_evaluation(result_with(decisions: [violating_decision]))

      result = Projects::UpdateService.new(own_project, actor, request_access_enabled: true).execute

      expect(result[:status]).to eq(:success)
      expect(result[:govern_warnings].sole).to include(policy: have_attributes(id: policy.id),
        settings: ['request_access_enabled'])
      expect(own_project.reload.read_attribute(:request_access_enabled)).to be(true)
    end
  end
end
