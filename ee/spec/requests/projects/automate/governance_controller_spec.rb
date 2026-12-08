# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Automate::GovernanceController, feature_category: :compliance_management do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  subject(:get_index) { get project_automate_governance_path(project) }

  def governance_data
    Nokogiri::HTML(response.body).at_css('#js-governance')
  end

  def permitted_tabs
    Gitlab::Json::SafeParser.parse(governance_data['data-permitted-tabs'])
  end

  before do
    stub_feature_flags(ai_governance_session_gate: false)
    stub_licensed_features(ai_features: true)
    group.namespace_settings.update!(duo_features_enabled: true)
    allow(::Ai::Catalog).to receive(:mcp_servers_available?).and_return(false)
    sign_in(user)
  end

  describe 'GET index' do
    before_all do
      group.add_owner(user)
    end

    context 'when licensed and the user can read tool rules' do
      it 'renders index with 200 status code' do
        get_index

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('data-ai-audit-events-storage-enabled')
        expect(response.body).to include(group_settings_gitlab_duo_configuration_index_path(group))
        expect(governance_data['data-editable']).to eq('true')
      end
    end

    context 'when the user is an owner of the top-level group' do
      it 'tells the page that the user can revoke user access and pushes its feature flag', :aggregate_failures do
        get_index

        expect(governance_data['data-can-revoke-user-access']).to eq('true')
        expect(response.body).to have_pushed_frontend_feature_flags(aiGovernanceRevokeUserAccessUi: true)
      end
    end

    context 'when the revoke user access UI feature flag is disabled' do
      before do
        stub_feature_flags(ai_governance_revoke_user_access_ui: false)
      end

      it 'pushes the feature flag as disabled and tells the page that the user cannot revoke user access',
        :aggregate_failures do
        get_index

        expect(response.body).to have_pushed_frontend_feature_flags(aiGovernanceRevokeUserAccessUi: false)
        expect(governance_data['data-can-revoke-user-access']).to eq('false')
      end
    end

    context 'when the revoke user access UI feature flag is enabled for another group only' do
      before do
        stub_feature_flags(ai_governance_revoke_user_access_ui: create(:group))
      end

      it 'pushes the feature flag as disabled and tells the page that the user cannot revoke user access',
        :aggregate_failures do
        get_index

        expect(response.body).to have_pushed_frontend_feature_flags(aiGovernanceRevokeUserAccessUi: false)
        expect(governance_data['data-can-revoke-user-access']).to eq('false')
      end
    end

    context 'when the revoke user access UI feature flag is enabled for the top-level group only' do
      before do
        stub_feature_flags(ai_governance_revoke_user_access_ui: group)
      end

      it 'tells the page that the user can revoke user access' do
        get_index

        expect(governance_data['data-can-revoke-user-access']).to eq('true')
      end
    end

    context 'when the user is a maintainer of the top-level group' do
      let_it_be(:maintainer) { create(:user, maintainer_of: group) }

      before do
        sign_in(maintainer)
      end

      it 'tells the page that the user cannot revoke user access' do
        get_index

        expect(governance_data['data-can-revoke-user-access']).to eq('false')
      end
    end

    context 'when the user is an owner of the project only' do
      let_it_be(:project_owner) { create(:user, owner_of: project) }

      before do
        sign_in(project_owner)
      end

      it 'tells the page that the user cannot revoke user access' do
        get_index

        expect(governance_data['data-can-revoke-user-access']).to eq('false')
      end
    end

    describe 'AI Governance setting' do
      it 'passes the effective setting and the GitLab Duo settings path while the gate is off', :aggregate_failures do
        get_index

        expect(governance_data['data-ai-governance-enabled']).to eq('true')
        expect(governance_data['data-ai-audit-events-settings-path'])
          .to eq(group_settings_gitlab_duo_configuration_index_path(group))
      end

      context 'with the ai_governance_session_gate feature flag enabled' do
        before do
          stub_feature_flags(ai_governance_session_gate: true)
        end

        it 'passes AI Governance as off and the Settings > Secure path', :aggregate_failures do
          get_index

          expect(governance_data['data-ai-governance-enabled']).to eq('false')
          expect(governance_data['data-ai-audit-events-settings-path']).to eq(project_settings_secure_path(project))
        end

        context 'with the ai_governance_settings_page feature flag disabled' do
          before do
            stub_feature_flags(ai_governance_settings_page: false)
          end

          it 'passes the GitLab Duo settings path' do
            get_index

            expect(governance_data['data-ai-audit-events-settings-path'])
              .to eq(group_settings_gitlab_duo_configuration_index_path(group))
          end
        end

        it 'passes AI Governance as on when the project turned it on' do
          project.project_setting.update!(ai_governance_enabled: true)

          get_index

          expect(governance_data['data-ai-governance-enabled']).to eq('true')
        end
      end
    end

    context 'when ClickHouse is enabled for analytics' do
      before do
        allow(::Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(true)
      end

      it 'tells the page whether to offer the Tool filter' do
        get_index

        expect(governance_data['data-click-house-enabled']).to eq('true')
      end
    end

    context 'when ClickHouse is disabled for analytics' do
      before do
        allow(::Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
      end

      it 'tells the page whether to offer the Tool filter' do
        get_index

        expect(governance_data['data-click-house-enabled']).to eq('false')
      end
    end

    context 'when AI features are not licensed' do
      before do
        stub_licensed_features(ai_features: false)
      end

      it 'renders index with 200 status code' do
        get_index

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    describe 'SkillGuard status' do
      def skillguard_status
        governance_data['data-skillguard-status']
      end

      before do
        stub_licensed_features(ai_features: true, project_level_compliance_dashboard: true,
          security_scan_profiles: true)
      end

      it 'passes the SkillGuard status of the project to the dashboard' do
        get_index

        expect(Gitlab::Json::SafeParser.parse(skillguard_status)).to eq(
          'licensed' => true,
          'available' => true,
          'configured' => false,
          'can_configure' => true,
          'configure_path' => project_security_configuration_path(project),
          'enabled' => false,
          'disabled_by_project' => false,
          'project_fixable' => false,
          'scanned' => false,
          'scan_failed' => false,
          'can_enable' => true,
          'settings_path' => edit_group_path(group, anchor: 'js-gitlab-duo-settings'),
          'can_enable_project' => true,
          'project_settings_path' => edit_project_path(project, anchor: 'js-gitlab-duo-settings')
        )
      end

      context 'when the ai_governance_skillguard_widget flag is disabled' do
        before do
          stub_feature_flags(ai_governance_skillguard_widget: false)
        end

        it 'does not compute the SkillGuard status' do
          expect(::Ai::Governance::SkillguardStatus).not_to receive(:new)

          get_index

          expect(skillguard_status).to be_nil
        end
      end

      context 'when the user cannot see the dashboard tab' do
        let_it_be(:guest_without_dashboard) { create(:user, guest_of: project) }

        before do
          sign_in(guest_without_dashboard)
        end

        it 'does not compute the SkillGuard status', :aggregate_failures do
          expect(::Ai::Governance::SkillguardStatus).not_to receive(:new)

          get_index

          expect(permitted_tabs).not_to include(::Ai::Governance::PageAvailability::DASHBOARD)
          expect(skillguard_status).to be_nil
        end
      end
    end

    context 'when the user is a guest' do
      let_it_be(:guest) { create(:user, guest_of: project) }

      before do
        sign_in(guest)
      end

      it 'renders index with no permitted tabs and read-only tool rules', :aggregate_failures do
        get_index

        expect(response).to have_gitlab_http_status(:ok)
        expect(permitted_tabs).to eq([])
        expect(governance_data['data-editable']).to eq('false')
      end
    end

    context 'when the user is a security manager' do
      # Rendering the sidebar for a Security Manager needs a personal namespace (User#already_forked?).
      let_it_be(:security_manager) { create(:user, :with_namespace) }

      before_all do
        group.add_security_manager(security_manager)
      end

      before do
        stub_licensed_features(ai_features: true, project_level_compliance_dashboard: true)
        sign_in(security_manager)
      end

      it 'renders index with the dashboard, audit events and connected agents tabs permitted', :aggregate_failures do
        get_index

        expect(response).to have_gitlab_http_status(:ok)
        expect(permitted_tabs).to eq(%w[dashboard agent-artifacts connected-agents])
      end
    end

    context 'when the project belongs to a personal namespace' do
      let_it_be(:personal_project) { create(:project, :in_user_namespace) }

      before do
        sign_in(personal_project.first_owner)
      end

      it 'renders 404' do
        get project_automate_governance_path(personal_project)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    it 'does not render with the project settings layout' do
      get_index

      expect(response.body).not_to include('js-search-settings-app')
    end
  end

  describe 'GET the legacy settings path' do
    it 'redirects to the new path' do
      get "/#{project.full_path}/-/settings/gitlab_duo/governance"

      expect(response).to redirect_to(project_automate_governance_path(project))
    end

    it 'keeps the query string' do
      get "/#{project.full_path}/-/settings/gitlab_duo/governance?tab=agent-artifacts"

      expect(response).to redirect_to(project_automate_governance_path(project, tab: 'agent-artifacts'))
    end
  end
end
