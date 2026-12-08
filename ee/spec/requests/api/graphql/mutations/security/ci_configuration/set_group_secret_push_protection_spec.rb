# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SetGroupSecretPushProtection', feature_category: :secret_detection do
  include GraphqlHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:current_user) { create(:user, maintainer_of: group) }

  let(:variables) { { namespace_path: group.full_path, secret_push_protection_enabled: true } }
  let(:mutation) { graphql_mutation(:set_group_secret_push_protection, variables) }
  let(:mutation_response) { graphql_mutation_response(:setGroupSecretPushProtection) }

  context 'when authorized' do
    before do
      stub_licensed_features(secret_push_protection: true)
    end

    it 'enables secret push protection for the group' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(response).to have_gitlab_http_status(:success)
      expect(mutation_response['errors']).to be_empty
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :update_security_setting do
      let(:user) { current_user }
      let(:boundary_object) { group }
      let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    end

    context 'when a settings change policy locks a project', :sidekiq_inline do
      include Govern::SettingsGateHelpers

      let_it_be(:locked_project) { create(:project, group: group) }
      let_it_be(:open_project) { create(:project, group: group) }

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
          refused: [locked_project])
      end

      it 'keeps the locked project value and updates the rest' do
        post_graphql_mutation(mutation, current_user: current_user)

        expect(response).to have_gitlab_http_status(:success)
        expect(mutation_response['errors']).to be_empty
        expect(locked_project.reload.security_setting.secret_push_protection_enabled).to be(false)
        expect(open_project.reload.security_setting.secret_push_protection_enabled).to be(true)
      end
    end
  end
end
