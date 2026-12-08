# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanProfiles::SecretPushProtectionGate, feature_category: :security_policy_management do
  include Govern::SettingsGateHelpers

  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:profile) { create(:security_scan_profile, namespace: group, scan_type: :secret_detection) }

  # Stamped with the opted-in group: the batch policy set drops a policy
  # whose container has not opted in.
  let_it_be_with_reload(:policy) do
    create(:govern_policy, namespace: group, organization: group.organization,
      trigger_type: 'project.before_settings_update', mode: :enforce, name: 'SPP baseline',
      rules: [{ 'type' => 'setting_validation', 'rego' => 'package governance',
                'value' => { 'setting' => 'secret_push_protection_enabled', 'value' => false } }])
  end

  let(:gated_profile) { profile }
  let(:push_profile_attached) { true }
  let(:refusal) do
    "Project '#{project.name}' (#{project.full_path}): " \
      "The setting secret_push_protection_enabled is locked by the policy 'SPP baseline'."
  end

  subject(:withheld) do
    described_class.new(profile: gated_profile, current_user: user)
      .withheld([project], push_profile_attached: push_profile_attached)
  end

  before do
    stub_application_setting(policy_store_experiment_enabled: true)
    stub_licensed_features(secret_push_protection: true, security_orchestration_policies: true,
      security_scan_profiles: true)
    stub_feature_flags(security_policies_v2: true)
    project.security_setting.update!(secret_push_protection_enabled: false)

    stub_settings_gate_lock(policy: policy, setting: 'secret_push_protection_enabled', value: false)
  end

  it 'withholds a project the change would turn secret push protection on for' do
    expect(withheld).to eq(project.id => refusal)
  end

  context 'when the change leaves no git push profile attached' do
    let(:push_profile_attached) { false }

    it { is_expected.to be_empty }
  end

  context 'when the project keeps another git push profile that already breaks the policy' do
    let(:other_profile) do
      create(:security_scan_profile, namespace: group, scan_type: :secret_detection, name: 'Other push profile')
    end

    subject(:withheld) do
      described_class.new(profile: profile, current_user: user)
        .withheld([project], push_profile_attached: false, keeps_other_profiles: true)
    end

    before do
      create(:security_scan_profile_trigger, scan_profile: other_profile, trigger_type: :git_push_event)
      create(:security_scan_profile_project, project: project, scan_profile: other_profile)
    end

    it 'leaves the existing noncompliance to the drift check' do
      expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

      expect(withheld).to be_empty
    end
  end

  context 'when the project setting already turns secret push protection on' do
    before do
      project.security_setting.update!(secret_push_protection_enabled: true)
    end

    it 'leaves the existing noncompliance to the drift check' do
      expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

      expect(withheld).to be_empty
    end
  end

  context 'when the policy locks secret push protection on' do
    let(:push_profile_attached) { false }

    before do
      create(:security_scan_profile_trigger, scan_profile: profile, trigger_type: :git_push_event)
      create(:security_scan_profile_project, project: project, scan_profile: profile)
      stub_settings_gate_lock(policy: policy, setting: 'secret_push_protection_enabled', value: true)
    end

    it 'withholds a project the change would turn secret push protection off for' do
      expect(withheld).to eq(project.id => refusal)
    end

    context 'when the project keeps another git push profile' do
      let(:other_profile) do
        create(:security_scan_profile, namespace: group, scan_type: :secret_detection, name: 'Other push profile')
      end

      subject(:withheld) do
        described_class.new(profile: profile, current_user: user)
          .withheld([project], push_profile_attached: false, keeps_other_profiles: keeps_other_profiles)
      end

      before do
        create(:security_scan_profile_trigger, scan_profile: other_profile, trigger_type: :git_push_event)
        create(:security_scan_profile_project, project: project, scan_profile: other_profile)
      end

      context 'when the other profiles are kept' do
        let(:keeps_other_profiles) { true }

        it { is_expected.to be_empty }

        it 'records the project as kept by the other profile' do
          gate = described_class.new(profile: profile, current_user: user)
          gate.withheld([project], push_profile_attached: false, keeps_other_profiles: true)

          expect(gate.kept_by_other_profile).to contain_exactly(project.id)
        end

        it 'ignores a deleted other profile' do
          other_profile.update!(deleted_at: Time.current)

          expect(withheld).to eq(project.id => refusal)
        end
      end

      context 'when the other profiles are not kept' do
        let(:keeps_other_profiles) { false }

        it { is_expected.to eq(project.id => refusal) }
      end
    end
  end

  context 'when no policy applies to a project' do
    # Opted in too, so only the policy set keeps it out of the engine.
    let_it_be(:ungoverned_project) do
      ungoverned_group = create(:group, organization: group.organization)
      ungoverned_group.namespace_settings.update!(policy_store_experiment_enabled: true)
      create(:project, group: ungoverned_group)
    end

    subject(:withheld) do
      described_class.new(profile: profile, current_user: user)
        .withheld([project, ungoverned_project], push_profile_attached: true)
    end

    it 'withholds only the governed project' do
      expect(withheld).to eq(project.id => refusal)
    end
  end

  context 'when the project has no security setting row' do
    let(:push_profile_attached) { false }

    before do
      project.security_setting.delete
    end

    it 'reads the setting as off' do
      expect(withheld).to be_empty
    end
  end

  context 'when the evaluation is undecided' do
    before do
      stub_feature_flags(policy_engine_fail_open_on_undecided_evaluation: false)
      stub_settings_gate_projects(policy: policy, setting: 'secret_push_protection_enabled', faulted: [project])
    end

    it 'withholds the project' do
      expect(withheld).to eq(
        project.id => "Project '#{project.name}' (#{project.full_path}): " \
          "#{Govern::PolicyEngine::SettingsChangeGate.undecided_message}")
    end
  end

  context 'when the gate raises' do
    before do
      allow(Govern::PolicyEngine::SettingsChangeGate).to receive(:for_project).and_raise(StandardError, 'boom')
    end

    it 'tracks the fault and withholds the project' do
      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(StandardError), subject_id: project.id)

      expect(withheld.keys).to contain_exactly(project.id)
    end
  end

  context 'when the profile is not a secret detection profile' do
    let(:gated_profile) { create(:security_scan_profile, namespace: group, scan_type: :sast) }

    it 'skips the evaluation' do
      expect(::Gitlab::PolicyStore).not_to receive(:list)

      expect(withheld).to be_empty
    end
  end

  context 'when no settings policy is active' do
    before do
      policy.update!(lifecycle_state: :disabled)
    end

    it 'skips the evaluation' do
      expect(Govern::PolicyEngine::EvaluateService).not_to receive(:new)

      expect(withheld).to be_empty
    end
  end

  context 'when only the projects the profile is attached to are gated' do
    subject(:withheld) do
      described_class.new(profile: profile, current_user: user)
        .withheld([project], push_profile_attached: true, linked_only: true)
    end

    it 'skips a project the profile is not attached to' do
      expect(withheld).to be_empty
    end

    it 'gates a project the profile is attached to' do
      create(:security_scan_profile_project, project: project, scan_profile: profile)

      expect(withheld).to eq(project.id => refusal)
    end
  end

  context 'when the policy store experiment is inactive' do
    before do
      stub_application_setting(policy_store_experiment_enabled: false)
    end

    it 'skips the evaluation' do
      expect(::Gitlab::PolicyStore).not_to receive(:list)

      expect(withheld).to be_empty
    end
  end
end
