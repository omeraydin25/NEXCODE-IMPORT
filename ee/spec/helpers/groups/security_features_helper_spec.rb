# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::SecurityFeaturesHelper, feature_category: :user_management do
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_refind(:group) { create(:group) }
  let_it_be_with_refind(:user) { create(:user) }

  before do
    allow(helper).to receive_messages(current_user: user, can?: false)

    allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?)
        .with(group)
        .and_return(false)
  end

  describe '#group_level_security_dashboard_available?' do
    where(:group_level_compliance_dashboard_enabled, :read_compliance_dashboard_permission, :result) do
      false | false | false
      true  | false | false
      false | true  | false
      true  | true  | true
    end

    with_them do
      before do
        stub_licensed_features(group_level_compliance_dashboard: group_level_compliance_dashboard_enabled)
        allow(helper).to receive(:can?).with(user, :read_compliance_dashboard, group).and_return(read_compliance_dashboard_permission)
      end

      it 'returns the expected result' do
        expect(helper.group_level_compliance_dashboard_available?(group)).to eq(result)
      end
    end
  end

  describe '#group_level_credentials_inventory_available?', :aggregate_failures, feature_category: :system_access do
    using RSpec::Parameterized::TableSyntax

    where(:group_owner?, :saas?, :licensed?, :result) do
      false | false | false | false
      false | false | false | false
      false | false | true  | false
      false | false | true  | false
      false | true  | false | false
      false | true  | false | false
      false | true  | true  | false
      false | true  | true  | false
      true  | false | false | false
      true  | false | false | false
      true  | false | true  | false
      true  | false | true  | false
      true  | true  | false | false
      true  | true  | false | false
      true  | true  | true  | true
    end

    subject { helper.group_level_credentials_inventory_available?(group) }

    with_them do
      before do
        access_level = group_owner? ? :owner : :maintainer
        group.add_member(user, access_level)
        stub_licensed_features(credentials_inventory: licensed?)
        allow(helper).to receive(:can?).with(user, :read_group_credentials_inventory, group).and_call_original
      end

      context 'for user', saas: params[:saas?] do
        it { is_expected.to eq(result) }
      end
    end
  end

  describe '#group_level_security_dashboard_data' do
    subject { helper.group_level_security_dashboard_data(group) }

    before do
      allow(helper).to receive_messages(current_user: :user, can?: true)
    end

    let(:has_projects) { 'false' }
    let(:dismissal_descriptions_json) do
      Gitlab::Json.parse(fixture_file('vulnerabilities/dismissal_descriptions.json', dir: 'ee')).to_json
    end

    let(:expected_data) do
      {
        projects_endpoint: "http://localhost/api/v4/groups/#{group.id}/projects",
        group_full_path: group.full_path,
        group_security_vulnerabilities_path: helper.group_security_vulnerabilities_path(group),
        no_vulnerabilities_svg_path: helper.image_path('illustrations/empty-state/empty-search-md.svg'),
        empty_state_svg_path: helper.image_path('illustrations/empty-state/empty-dashboard-md.svg'),
        security_dashboard_empty_svg_path: helper.image_path('illustrations/empty-state/empty-secure-md.svg'),
        vulnerabilities_export_endpoint: "/api/v4/security/groups/#{group.id}/vulnerability_exports",
        vulnerabilities_pdf_export_endpoint: "/api/v4/security/groups/#{group.id}/vulnerability_exports?export_format=pdf",
        can_admin_vulnerability: 'true',
        can_confirm_vulnerability: 'true',
        can_resolve_vulnerability: 'true',
        can_revert_vulnerability: 'true',
        can_dismiss_vulnerability: 'true',
        can_update_vulnerability_severity: 'true',
        can_view_false_positive: 'false',
        has_projects: has_projects,
        dismissal_descriptions: dismissal_descriptions_json,
        show_retention_alert: 'false',
        manage_duo_settings_path: "/groups/#{group.full_path}/-/edit#js-gitlab-duo-settings",
        scan_profiles_path: "/groups/#{group.full_path}/-/security/configuration?tab=automated-triage-and-remediation",
        experiment_features_enabled: 'false',
        duo_agent_platform_available: 'false'
      }
    end

    context 'when it does not have projects' do
      it { is_expected.to eq(expected_data) }
    end

    context 'when it has projects' do
      let(:has_projects) { 'true' }

      before do
        create(:project, :public, group: group)
      end

      it { is_expected.to eq(expected_data) }
    end

    context 'with a custom role that can dismiss but not admin vulnerabilities' do
      let(:role) { create(:member_role, :guest, :dismiss_vulnerability, namespace: group) }

      before do
        create(:group_member, :guest, user: user, source: group, member_role: role)
        stub_licensed_features(custom_roles: true, security_dashboard: true)
        allow(helper).to receive(:current_user).and_return(user)
        allow(helper).to receive(:can?).and_call_original
      end

      it 'sends only the status permissions the user has' do
        expect(helper.group_level_security_dashboard_data(group)).to include(
          can_admin_vulnerability: 'false',
          can_confirm_vulnerability: 'false',
          can_resolve_vulnerability: 'false',
          can_revert_vulnerability: 'false',
          can_dismiss_vulnerability: 'true'
        )
      end
    end

    context 'with a custom role that can update severity but not admin vulnerabilities' do
      let(:role) { create(:member_role, :guest, :update_vulnerability_severity, namespace: group) }

      before do
        create(:group_member, :guest, user: user, source: group, member_role: role)
        stub_licensed_features(custom_roles: true, security_dashboard: true)
        allow(helper).to receive(:current_user).and_return(user)
        allow(helper).to receive(:can?).and_call_original
      end

      it 'sends the severity permission without admin_vulnerability' do
        expect(helper.group_level_security_dashboard_data(group)).to include(
          can_admin_vulnerability: 'false',
          can_update_vulnerability_severity: 'true'
        )
      end
    end

    context 'when it does not have projects but has subgroups that do' do
      let(:subgroup) { create(:group, parent: group) }
      let(:has_projects) { 'true' }

      before do
        create(:project, :public, group: subgroup)
      end

      it { is_expected.to eq(expected_data) }
    end
  end

  describe '#group_level_security_inventory_data' do
    let(:group) { build_stubbed(:group) }

    let(:expected_group_level_security_inventory_data) do
      {
        group_full_path: group.full_path,
        group_id: group.id,
        root_group_name: group.name,
        can_manage_attributes: 'false',
        can_read_attributes: 'false',
        can_apply_profiles: 'false',
        can_read_scan_profiles: 'false',
        show_new_labels: 'true',
        can_admin_root_group: 'false',
        duo_settings_path: nil,
        group_owners_path: group_group_members_path(group.root_ancestor, max_role: "static-#{Gitlab::Access::OWNER}"),
        group_manage_attributes_path: group_security_configuration_path(group.root_ancestor, tab: 'attributes'),
        new_project_path: new_project_path(namespace_id: group.id),
        show_blsa_spotlight: 'false',
        root_group_id: group.root_ancestor.id
      }
    end

    subject(:group_level_security_inventory_data) do
      helper.group_level_security_inventory_data(group)
    end

    before do
      allow(::Security::NavIndicator).to receive(:show_new_labels?).and_return(true)
      allow(::Ai::Catalog::FoundationalFlow::BlSecurity::Definition)
        .to receive(:spotlight_eligible_for?).and_return(false)
    end

    it 'builds correct hash' do
      expect(group_level_security_inventory_data).to eq(expected_group_level_security_inventory_data)
    end

    context 'when the New labels are not shown' do
      before do
        allow(::Security::NavIndicator).to receive(:show_new_labels?).and_return(false)
      end

      it 'turns the New labels off' do
        expect(group_level_security_inventory_data).to include(show_new_labels: 'false')
      end
    end

    context 'when the spotlight is eligible' do
      before do
        allow(::Ai::Catalog::FoundationalFlow::BlSecurity::Definition)
          .to receive(:spotlight_eligible_for?).and_return(true)
      end

      it 'shows the spotlight' do
        expect(group_level_security_inventory_data[:show_blsa_spotlight]).to eq('true')
      end

      context 'when the user already dismissed it at the root group' do
        before do
          allow(user).to receive(:dismissed_callout_for_group?)
            .with(feature_name: :blsa_mythos_access_spotlight, group: group.root_ancestor)
            .and_return(true)
        end

        it 'hides the spotlight' do
          expect(group_level_security_inventory_data[:show_blsa_spotlight]).to eq('false')
        end
      end
    end

    context 'when the user can administer the root group' do
      before do
        allow(helper).to receive(:can?).with(user, :admin_group, group.root_ancestor).and_return(true)
      end

      it 'includes the Duo settings path of the root group' do
        expect(group_level_security_inventory_data).to include(
          can_admin_root_group: 'true',
          duo_settings_path: group.root_ancestor.duo_settings_path
        )
      end
    end

    context 'with a nested subgroup' do
      let(:subgroup) { build_stubbed(:group, parent: group) }
      let(:nested_subgroup) { build_stubbed(:group, parent: subgroup) }

      it 'names the root ancestor' do
        expect(helper.group_level_security_inventory_data(nested_subgroup)).to include(
          root_group_name: group.name
        )
      end
    end
  end

  describe '#group_security_discover_data' do
    let(:group) { build_stubbed(:group) }

    let(:content) { 'discover-group-security' }

    let(:expected_group_security_discover_data) do
      {

        link: {
          main: new_trial_registration_path(glm_source: 'gitlab.com', glm_content: content),
          secondary: group_billings_path(group.root_ancestor, source: content)
        }
      }
    end

    subject(:group_security_discover_data) do
      helper.group_security_discover_data(group)
    end

    it 'builds correct hash' do
      expect(group_security_discover_data).to eq(expected_group_security_discover_data)
    end
  end
end
