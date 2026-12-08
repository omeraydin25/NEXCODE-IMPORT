# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecurityHelper, feature_category: :vulnerability_management do
  include VulnerabilitiesHelper

  describe '#instance_security_dashboard_data' do
    let_it_be(:group) { create(:group) }
    let_it_be(:has_group) { true }
    let_it_be(:project) { create(:project, namespace: group) }

    let_it_be(:current_user) { create(:user) }
    let_it_be(:expected_can_admin_vulnerability) { 'true' }

    let(:dismissal_descriptions_json) do
      Gitlab::Json.parse(fixture_file('vulnerabilities/dismissal_descriptions.json', dir: 'ee')).to_json
    end

    before do
      stub_licensed_features(security_dashboard: true)
      project.namespace.add_maintainer(current_user) if has_group
      create(:users_security_dashboard_project, user: current_user, project: project)

      allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?)
        .and_return(false)
    end

    subject { instance_security_dashboard_data }

    it 'returns vulnerability, project, feedback, asset, and docs paths for the instance security dashboard' do
      is_expected.to eq({
        no_vulnerabilities_svg_path: image_path('illustrations/empty-state/empty-search-md.svg'),
        empty_state_svg_path: image_path('illustrations/empty-state/empty-radar-md.svg'),
        security_dashboard_empty_svg_path: image_path('illustrations/empty-state/empty-secure-md.svg'),
        project_add_endpoint: security_projects_path,
        project_list_endpoint: security_projects_path,
        instance_dashboard_settings_path: settings_security_dashboard_path,
        vulnerabilities_export_endpoint: api_v4_security_vulnerability_exports_path,
        vulnerabilities_pdf_export_endpoint: "#{api_v4_security_vulnerability_exports_path}?export_format=pdf",
        can_admin_vulnerability: expected_can_admin_vulnerability,
        can_confirm_vulnerability: 'true',
        can_resolve_vulnerability: 'true',
        can_revert_vulnerability: 'true',
        can_dismiss_vulnerability: 'true',
        false_positive_doc_url: help_page_path('user/application_security/vulnerabilities/_index.md'),
        can_view_false_positive: 'false',
        has_projects: 'true',
        dismissal_descriptions: dismissal_descriptions_json,
        show_retention_alert: 'false',
        experiment_features_enabled: 'false',
        duo_agent_platform_available: 'false'
      })
    end

    context 'for can_admin_vulnerability' do
      subject { instance_security_dashboard_data[:can_admin_vulnerability] }

      context 'when user is not an auditor' do
        context 'when the user has admin privileges on all projects requested' do
          it 'can_admin_vulnerability is true' do
            is_expected.to eq(expected_can_admin_vulnerability)
          end
        end

        context 'when the user does not have admin privileges on all projects requested' do
          let_it_be(:expected_can_admin_vulnerability) { 'false' }
          let_it_be(:project2) { create(:project, namespace: group) }

          before do
            project2.namespace.add_guest(current_user) if has_group
            create(:users_security_dashboard_project, user: current_user, project: project2)
          end

          it 'can_admin_vulnerability is false' do
            is_expected.to eq(expected_can_admin_vulnerability)
          end
        end

        context 'when the project is on a personal namespace' do
          let_it_be(:current_user) { create(:user, :with_namespace) }
          let_it_be(:project) { create(:project, namespace: current_user.namespace) }
          let_it_be(:has_group) { false }

          it 'can_admin_vulnerability is true' do
            is_expected.to eq(expected_can_admin_vulnerability)
          end
        end
      end

      context 'when user is auditor' do
        let_it_be(:current_user) { create(:user, :auditor) }
        let_it_be(:expected_can_admin_vulnerability) { 'false' }

        it 'can_admin_vulnerability is false' do
          is_expected.to eq(expected_can_admin_vulnerability)
        end

        it 'sends false for every status permission' do
          expect(instance_security_dashboard_data).to include(
            can_confirm_vulnerability: 'false',
            can_resolve_vulnerability: 'false',
            can_revert_vulnerability: 'false',
            can_dismiss_vulnerability: 'false'
          )
        end
      end
    end

    context 'when the user has no projects in the dashboard' do
      let_it_be(:has_group) { false }

      it 'sends false for every vulnerability permission' do
        is_expected.to include(
          has_projects: 'false',
          can_admin_vulnerability: 'false',
          can_confirm_vulnerability: 'false',
          can_resolve_vulnerability: 'false',
          can_revert_vulnerability: 'false',
          can_dismiss_vulnerability: 'false'
        )
      end
    end

    # The dashboard only lists projects where the user is at least a Developer.
    context 'with a custom role that can dismiss but not admin vulnerabilities' do
      let_it_be(:has_group) { false }
      let_it_be(:role) { create(:member_role, :developer, :dismiss_vulnerability, namespace: group) }

      before_all do
        create(:group_member, :developer, user: current_user, source: group, member_role: role)
      end

      before do
        stub_licensed_features(custom_roles: true, security_dashboard: true)
      end

      it 'sends only the status permissions the user has' do
        is_expected.to include(
          can_admin_vulnerability: 'false',
          can_confirm_vulnerability: 'false',
          can_resolve_vulnerability: 'false',
          can_revert_vulnerability: 'false',
          can_dismiss_vulnerability: 'true'
        )
      end

      context 'when the user cannot dismiss on every project in the dashboard' do
        let_it_be(:other_project) { create(:project, :in_group) }

        before_all do
          other_project.add_developer(current_user)
          create(:users_security_dashboard_project, user: current_user, project: other_project)
        end

        it 'does not send the dismiss permission' do
          is_expected.to include(can_dismiss_vulnerability: 'false')
        end
      end
    end
  end

  describe '#instance_security_settings_data' do
    subject { instance_security_settings_data }

    context 'when user is not auditor' do
      let(:current_user) { build_stubbed(:user) }

      it { is_expected.to eq({ is_auditor: "false" }) }
    end

    context 'when user is auditor' do
      let(:current_user) { build_stubbed(:user, :auditor) }

      it { is_expected.to eq({ is_auditor: "true" }) }
    end
  end
end
