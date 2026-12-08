# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Settings::CiCdController, feature_category: :security_policy_management do
  include Govern::SettingsGateHelpers

  let_it_be(:group) do
    create(:group).tap { |group| group.namespace_settings.update!(policy_store_experiment_enabled: true) }
  end

  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, owner_of: group) }

  let(:policy) do
    build_stubbed(:govern_policy, namespace: group, organization: project.organization,
      trigger_type: 'project.before_settings_update', mode: :enforce, name: 'Baseline',
      rules: [{ 'type' => 'setting_validation', 'rego' => 'package governance',
                'value' => { 'setting' => 'builds_access_level', 'value' => 'enabled' } }],
      actions: [{ 'type' => 'block', 'value' => { 'message' => 'Keep CI/CD on.' } }])
  end

  before do
    stub_policy_store_experiment(project.organization)

    sign_in(user)
  end

  describe 'PATCH #update with an enforce-mode settings policy' do
    it 'refuses the change and the alert still links the policy after the redirect', :aggregate_failures do
      stub_settings_gate_evaluation(policy: policy, setting: 'builds_access_level',
        expected: 'enabled', actual: 'disabled', message: 'Keep CI/CD on.')

      patch project_settings_ci_cd_path(project), params: { project: { builds_enabled: '0' } }

      expect(response).to redirect_to(project_settings_ci_cd_path(project))

      follow_redirect!

      link = "<a href=\"#{group_security_policy_store_path(group, policy.id)}\">Baseline</a>"
      expect(response.body).to include(
        "The setting builds_access_level is locked by the policy &#39;#{link}&#39;. Keep CI/CD on.")
      expect(project.reload.builds_enabled?).to be(true)
    end
  end
end
