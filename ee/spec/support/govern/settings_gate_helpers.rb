# frozen_string_literal: true

module Govern
  module SettingsGateHelpers
    # Activates every switch the settings gate checks: the instance and
    # organization experiment opt-ins, the license, and the feature flag.
    def stub_policy_store_experiment(organization)
      stub_application_setting(policy_store_experiment_enabled: true)
      stub_licensed_features(security_orchestration_policies: true)
      stub_feature_flags(security_policies_v2: true)
      ::Organizations::OrganizationSetting.for(organization.id).update!(policy_store_experiment_enabled: true)
    end

    # Stubs the engine per evaluated project: `refused` projects get one
    # matched block decision from `policy`, `faulted` projects an undecidable
    # result, and every other project an empty pass.
    def stub_settings_gate_projects(policy:, setting:, refused: [], faulted: [])
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new) do |subject:, **|
        result =
          if refused.include?(subject)
            refusing_evaluation_result(policy, setting)
          elsif faulted.include?(subject)
            Govern::PolicyEngine::EvaluateService::Result.new(verdict: :undecidable, error: 'store unreachable')
          else
            Govern::PolicyEngine::EvaluateService::Result.new(verdict: :allow)
          end

        instance_double(Govern::PolicyEngine::EvaluateService, execute: result)
      end
    end

    # Stubs the engine as a policy that locks `setting` to `value`: an
    # evaluated context that reports another value gets a block decision.
    def stub_settings_gate_lock(policy:, setting:, value:)
      allow(Govern::PolicyEngine::EvaluateService).to receive(:new) do |context:, **|
        result =
          if context.dig('project', 'settings', setting) == value
            Govern::PolicyEngine::EvaluateService::Result.new(verdict: :allow)
          else
            refusing_evaluation_result(policy, setting)
          end

        instance_double(Govern::PolicyEngine::EvaluateService, execute: result)
      end
    end

    def refusing_evaluation_result(policy, setting)
      decision = {
        policy_id: policy.id, matched: true, error: nil,
        actions: [{ action_type: 'block', message: nil, params: {}, gating: true }],
        reasons: [{ message: 'violation',
                    details: { 'path' => "project.settings.#{setting}", 'expected' => false, 'actual' => true } }]
      }

      Govern::PolicyEngine::EvaluateService::Result.new(
        verdict: :deny, decisions: [decision], identifier: 'x', error: nil, policies: { policy.id => policy })
    end

    # Replaces the policy lookup and engine call behind SettingsChangeGate with
    # one matched decision, so a spec needs no stored policy.
    def stub_settings_gate_evaluation(policy:, setting:, expected:, actual:, message:)
      decision = {
        policy_id: policy.id, matched: true, error: nil,
        actions: [{ action_type: 'block', message: message, params: {}, gating: true }],
        reasons: [{ message: 'violation',
                    details: { 'path' => "project.settings.#{setting}", 'expected' => expected, 'actual' => actual } }]
      }
      decided = Govern::PolicyEngine::DecidedPolicy.new(
        id: policy.id, organization_id: policy.organization_id, name: policy.name, mode: policy.mode,
        version: policy.version, namespace_id: policy.namespace_id, trigger_type: policy.trigger_type,
        violation_details: policy.violation_details)
      result = Govern::PolicyEngine::EvaluateService::Result.new(
        verdict: :allow, decisions: [decision], identifier: 'x', error: nil, policies: { policy.id => decided })

      allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
        .with(hash_including(trigger: 'project.before_settings_update'))
        .and_return(instance_double(Govern::PolicyEngine::EvaluateService, execute: result))
    end

    # Replaces the engine call behind SettingsChangeGate with an undecidable
    # result, as EvaluateService returns when the policy store cannot answer.
    def stub_settings_gate_fault
      result = Govern::PolicyEngine::EvaluateService::Result.new(
        verdict: :undecidable, decisions: [], identifier: nil, error: 'store unreachable', policies: {})

      allow(Govern::PolicyEngine::EvaluateService).to receive(:new)
        .with(hash_including(trigger: 'project.before_settings_update'))
        .and_return(instance_double(Govern::PolicyEngine::EvaluateService, execute: result))
    end
  end
end

# A project whose secret_push_protection_enabled is off and governed by a
# policy in `policy_mode`, with the instance opt-in, license, and feature flag
# stubbed on. Shared by the specs of all secret push protection write paths.
RSpec.shared_context 'with a settings change policy on secret_push_protection_enabled' do
  include Govern::SettingsGateHelpers

  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be_with_reload(:gated_project) { create(:project, group: group) }

  let(:policy_mode) { :enforce }

  let(:policy) do
    build_stubbed(:govern_policy, :without_namespace, organization: gated_project.organization,
      trigger_type: 'project.before_settings_update', mode: policy_mode, name: 'SPP baseline',
      rules: [{ 'type' => 'setting_validation', 'rego' => 'package governance',
                'value' => { 'setting' => 'secret_push_protection_enabled', 'value' => false } }])
  end

  before do
    gated_project.security_setting.update!(secret_push_protection_enabled: false)
    stub_application_setting(policy_store_experiment_enabled: true)
    stub_licensed_features(secret_push_protection: true, security_orchestration_policies: true)
    stub_feature_flags(security_policies_v2: true)
  end

  def stub_violation
    stub_settings_gate_evaluation(policy: policy, setting: 'secret_push_protection_enabled',
      expected: false, actual: true, message: nil)
  end
end
