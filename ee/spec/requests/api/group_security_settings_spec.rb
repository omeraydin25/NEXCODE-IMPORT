# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::GroupSecuritySettings, :aggregate_failures, feature_category: :security_testing_configuration do
  describe 'PUT /groups/:id/security_settings' do
    let_it_be(:group) { create(:group) }
    let_it_be(:maintainer) { create(:user, maintainer_of: group) }
    let_it_be(:developer) { create(:user, developer_of: group) }
    let_it_be(:project1) { create(:project, group: group) }
    let_it_be(:project2) { create(:project, group: group) }
    let(:url) { "/groups/#{group.id}/security_settings" }

    context 'when user is not authenticated' do
      it 'returns 401 Unauthorized' do
        put api(url)
        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when user is authenticated' do
      before do
        stub_licensed_features(secret_push_protection: true)
        allow(::Security::Configuration::SetGroupSecretPushProtectionWorker).to receive(:perform_async)
      end

      it 'when user is not a maintainer' do
        put api(url, developer), params: { secret_push_protection_enabled: true }
        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'updates group security settings for users with Maintainer role' do
        put api(url, maintainer), params: { secret_push_protection_enabled: true }

        expect(::Security::Configuration::SetGroupSecretPushProtectionWorker)
          .to have_received(:perform_async)
          .with(group.id, true, maintainer.id, nil)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['errors']).to be_empty
        expect(json_response['secret_push_protection_enabled']).to be(true)
      end

      it 'updates group security settings with projects to exclude' do
        put api(url, maintainer),
          params: { secret_push_protection_enabled: true, projects_to_exclude: [project1.id, project2.id] }

        expect(::Security::Configuration::SetGroupSecretPushProtectionWorker)
          .to have_received(:perform_async)
          .with(group.id, true, maintainer.id, [project1.id, project2.id])

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['errors']).to be_empty
        expect(json_response['secret_push_protection_enabled']).to be(true)
      end

      it_behaves_like 'authorizing granular token permissions', :update_security_setting do
        let(:boundary_object) { group }
        let(:user) { maintainer }
        let(:request) do
          put api(url, personal_access_token: pat), params: { secret_push_protection_enabled: true }
        end
      end
    end

    context 'when a settings change policy locks a project', :sidekiq_inline do
      include Govern::SettingsGateHelpers

      let_it_be(:policy) do
        create(:govern_policy, :without_namespace, organization: group.organization,
          trigger_type: 'project.before_settings_update', mode: :enforce, name: 'SPP baseline',
          rules: [{ 'type' => 'setting_validation', 'rego' => 'package governance',
                    'value' => { 'setting' => 'secret_push_protection_enabled', 'value' => false } }])
      end

      before do
        stub_application_setting(policy_store_experiment_enabled: true)
        stub_licensed_features(secret_push_protection: true, security_orchestration_policies: true)
        stub_feature_flags(security_policies_v2: true)
        ::Organizations::OrganizationSetting.for(group.organization_id).update!(policy_store_experiment_enabled: true)

        stub_settings_gate_projects(policy: policy, setting: 'secret_push_protection_enabled',
          refused: [project1])
      end

      it 'keeps the locked project value and updates the rest' do
        put api(url, maintainer), params: { secret_push_protection_enabled: true }

        expect(response).to have_gitlab_http_status(:ok)
        expect(project1.reload.security_setting.secret_push_protection_enabled).to be(false)
        expect(project2.reload.security_setting.secret_push_protection_enabled).to be(true)
      end
    end
  end
end
