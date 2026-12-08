# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Settings::SecureController, feature_category: :ai_governance do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user) }

  before do
    sign_in(user)
  end

  shared_examples 'renders 404' do
    it 'renders 404' do
      request

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe 'GET /:namespace/:project/-/settings/secure' do
    subject(:request) { get project_settings_secure_path(project) }

    context 'when the user is a maintainer' do
      before_all do
        project.add_maintainer(user)
      end

      it 'renders the page with the AI Governance section', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('js-ai-governance-settings')
      end

      context 'when the ai_governance_settings_page feature flag is disabled' do
        before do
          stub_feature_flags(ai_governance_settings_page: false)
        end

        it_behaves_like 'renders 404'
      end
    end

    context 'when the user is a developer' do
      before_all do
        project.add_developer(user)
      end

      it_behaves_like 'renders 404'
    end

    context 'when the user is a guest' do
      before_all do
        project.add_guest(user)
      end

      it_behaves_like 'renders 404'
    end
  end

  describe 'PATCH /:namespace/:project/-/settings/secure/ai_governance' do
    let(:params) { { project: { ai_governance_enabled: true } } }

    subject(:request) { patch ai_governance_project_settings_secure_path(project), params: params }

    context 'when the user is an owner' do
      before_all do
        project.add_owner(user)
      end

      it 'updates AI Governance for the project', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(project.reload.project_setting.ai_governance_enabled).to be(true)
      end

      context 'when updating AI audit events storage' do
        let(:params) { { project: { ai_governance_enabled: true, ai_audit_events_storage_enabled: true } } }

        it 'updates both settings', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(project.reload.project_setting.ai_governance_enabled).to be(true)
          expect(project.project_setting.ai_audit_events_storage_enabled).to be(true)
        end
      end

      context 'when updating the AI Governance sub-settings' do
        let(:params) do
          {
            project: {
              ai_governance_dap_dashboard_enabled: true,
              ai_governance_external_agents_dashboard_enabled: true,
              ai_governance_mcp_auditing_enabled: true
            }
          }
        end

        it 'updates the settings', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(project.reload.project_setting).to have_attributes(params[:project])
        end
      end

      context 'when the group locks AI Governance' do
        before do
          group.reload.namespace_settings.update!(ai_governance_enabled: false, lock_ai_governance_enabled: true)
        end

        it 'returns an error and does not change the setting', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:unprocessable_entity)
          expect(Gitlab::Json::SafeParser.parse(response.body)['message']).to be_present
          expect(project.reload.project_setting.ai_governance_enabled).to be(false)
        end
      end

      context 'when the ai_governance_settings_page feature flag is disabled' do
        before do
          stub_feature_flags(ai_governance_settings_page: false)
        end

        it_behaves_like 'renders 404'
      end
    end

    context 'when the user is a maintainer' do
      before_all do
        project.add_maintainer(user)
      end

      it 'updates AI Governance', :aggregate_failures do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(project.reload.project_setting.ai_governance_enabled).to be(true)
      end

      context 'when updating AI audit events storage' do
        let(:params) { { project: { ai_audit_events_storage_enabled: true } } }

        it 'does not change the storage setting', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(project.reload.project_setting.ai_audit_events_storage_enabled).to be(false)
        end
      end

      context 'when updating the AI Governance sub-settings' do
        let(:params) { { project: { ai_governance_mcp_auditing_enabled: true } } }

        it 'does not change the setting', :aggregate_failures do
          request

          expect(response).to have_gitlab_http_status(:ok)
          expect(project.reload.project_setting.ai_governance_mcp_auditing_enabled).to be(false)
        end
      end
    end

    context 'when the user is a developer' do
      before_all do
        project.add_developer(user)
      end

      it_behaves_like 'renders 404'
    end

    context 'when the user is a guest' do
      before_all do
        project.add_guest(user)
      end

      it_behaves_like 'renders 404'
    end
  end
end
