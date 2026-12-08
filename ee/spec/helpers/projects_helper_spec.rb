# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ProjectsHelper, feature_category: :shared do
  include ::EE::GeoHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be_with_refind(:project) { create(:project) }
  let_it_be(:root_group) { create(:group) }
  let_it_be(:group_project) { create(:project, group: root_group) }
  let_it_be(:personal_project) { create(:project, :in_user_namespace) }

  before do
    helper.instance_variable_set(:@project, project)
  end

  describe '#empty_repository_first_files_description' do
    let(:empty_project) { build_stubbed(:project, :empty_repo) }

    before do
      allow(empty_project).to receive(:mirror?).and_return(mirror)
    end

    subject(:description) { helper.empty_repository_first_files_description(empty_project) }

    context 'when the project is a pull mirror' do
      let(:mirror) { true }

      it 'says the files come from the mirror' do
        expect(description).to eq('Files appear here after the pull mirror updates from its source.')
      end

      context 'when the project is read-only' do
        before do
          allow(empty_project).to receive(:self_or_ancestors_archived?).and_return(true)
        end

        it 'says files cannot be added' do
          expect(description).to eq('Files cannot be added while this project is read-only.')
        end
      end
    end

    context 'when the project is not a pull mirror' do
      let(:mirror) { false }

      it 'names the roles that can add the first files' do
        expect(description).to have_link('Who can add the first files?')
      end
    end
  end

  describe 'default_clone_protocol' do
    context 'when gitlab.config.kerberos is enabled and user is logged in' do
      it 'returns krb5 as default protocol' do
        allow(Gitlab.config.kerberos).to receive(:enabled).and_return(true)
        allow(helper).to receive(:current_user).and_return(double)

        expect(helper.send(:default_clone_protocol)).to eq('krb5')
      end
    end
  end

  describe '#show_no_ssh_key_message?' do
    let(:group) do
      build_stubbed(:group, namespace_settings: build_stubbed(:namespace_settings, enforce_ssh_certificates: true))
    end

    let(:project) { build_stubbed(:project, group: group) }

    context 'when ssh certificates are enforced' do
      it 'returns false' do
        expect(helper.show_no_ssh_key_message?(project)).to be_falsey
      end
    end
  end

  describe '#show_compliance_frameworks_info?' do
    context 'when feature is licensed' do
      before do
        stub_licensed_features(custom_compliance_frameworks: true)
      end

      it 'returns false if compliance framework setting is not present' do
        expect(helper.show_compliance_frameworks_info?(project)).to be_falsey
      end

      it 'returns true if compliance framework setting is present' do
        project = build(:project, :with_compliance_framework)

        expect(helper.show_compliance_frameworks_info?(project)).to be_truthy
      end
    end

    context 'when feature is unlicensed' do
      before do
        stub_licensed_features(custom_compliance_frameworks: false)
      end

      it 'returns false if compliance framework setting is not present' do
        expect(helper.show_compliance_frameworks_info?(project)).to be_falsey
      end

      it 'returns false if compliance framework setting is present' do
        project = build_stubbed(:project, :with_compliance_framework)

        expect(helper.show_compliance_frameworks_info?(project)).to be_falsey
      end
    end
  end

  describe '#compliance_center_path' do
    it 'returns the path to the project security compliance dashboard' do
      expect(helper.compliance_center_path(project))
        .to eq(project_security_compliance_dashboard_path(project, vueroute: "frameworks"))
    end
  end

  describe '#membership_locked?' do
    let(:project) { build_stubbed(:project, group: group) }
    let(:group) { nil }

    context 'when project has no group' do
      let(:project) { Project.new }

      it 'is false' do
        expect(helper).not_to be_membership_locked
      end
    end

    context 'with group_membership_lock enabled' do
      let(:group) { build_stubbed(:group, membership_lock: true) }

      it 'is true' do
        expect(helper).to be_membership_locked
      end
    end

    context 'with global LDAP membership lock enabled' do
      before do
        stub_application_setting(lock_memberships_to_ldap: true)
      end

      context 'and group membership_lock disabled' do
        let(:group) { build_stubbed(:group, membership_lock: false) }

        it 'is true' do
          expect(helper).to be_membership_locked
        end
      end
    end

    context 'with SAML membership lock enabled and group membership_lock disabled' do
      before do
        stub_application_setting(lock_memberships_to_saml: true)
      end

      let(:group) { build_stubbed(:group, membership_lock: false) }

      it 'is true' do
        expect(helper).to be_membership_locked
      end
    end
  end

  describe '#group_project_templates_count' do
    let_it_be(:user) { create(:user) }
    let_it_be(:parent_group) { create(:group, name: 'parent-group') }
    let_it_be(:template_group) { create(:group, parent: parent_group, name: 'template-group') }
    let_it_be_with_reload(:template_project) { create(:project, group: template_group, name: 'template-project') }

    before_all do
      create(:namespace_template_setting, namespace: parent_group, custom_project_templates_group_id: template_group.id)
      parent_group.add_owner(user)
    end

    before do
      stub_licensed_features(group_project_templates: true)
      allow(helper).to receive_messages(current_user: user)
    end

    subject(:group_project_templates_count) { helper.group_project_templates_count(parent_group.id) }

    it { is_expected.to eq 1 }

    it 'uses GroupTemplatesFinder' do
      expect(Projects::GroupTemplatesFinder).to receive(:new).with(user, parent_group.id).and_call_original

      group_project_templates_count
    end

    context 'when template project is pending deletion' do
      before do
        template_project.update!(marked_for_deletion_at: Date.current)
      end

      it { is_expected.to eq 0 }
    end

    context 'when template project is archived' do
      before do
        template_project.update!(archived: true)
      end

      it { is_expected.to eq 0 }
    end
  end

  describe '#show_built_in_project_templates_tab?' do
    subject(:show_built_in) { helper.show_built_in_project_templates_tab? }

    context 'when creating a project in a group' do
      let(:parent_group) { build_stubbed(:group) }

      before do
        helper.instance_variable_set(:@parent_group, parent_group)
      end

      it 'delegates to the group predicate' do
        expect(parent_group).to receive(:allow_built_in_project_templates?).and_return(false)

        expect(show_built_in).to be false
      end

      it 'returns true when the group allows built-in templates' do
        allow(parent_group).to receive(:allow_built_in_project_templates?).and_return(true)

        expect(show_built_in).to be true
      end
    end

    context 'when creating a personal project (no parent group)' do
      before do
        helper.instance_variable_set(:@parent_group, nil)
      end

      it 'delegates to the application setting predicate' do
        expect(::Gitlab::CurrentSettings.current_application_settings)
          .to receive(:allow_instance_built_in_project_templates?).and_return(false)

        expect(show_built_in).to be false
      end

      it 'returns true when the instance allows built-in templates' do
        allow(::Gitlab::CurrentSettings.current_application_settings)
          .to receive(:allow_instance_built_in_project_templates?).and_return(true)

        expect(show_built_in).to be true
      end
    end
  end

  describe '#project_template_tab_state' do
    using RSpec::Parameterized::TableSyntax

    subject(:tab_state) { helper.project_template_tab_state }

    before do
      allow(helper).to receive_messages(
        show_built_in_project_templates_tab?: show_built_in,
        params: { tab: tab_param }
      )
      allow(::Gitlab::Saas).to receive(:feature_available?)
        .with(:hide_project_instance_tab).and_return(hide_instance)
    end

    # rubocop:disable Layout/LineLength -- Readability of the table is preferred
    where(:show_built_in, :hide_instance, :tab_param, :expected) do
      true  | false | nil     | { show_built_in: true,  show_instance: true,  activate_group: false, activate_built_in: true,  activate_instance: false }
      false | false | nil     | { show_built_in: false, show_instance: true,  activate_group: false, activate_built_in: false, activate_instance: true }
      true  | true  | nil     | { show_built_in: true,  show_instance: false, activate_group: false, activate_built_in: true,  activate_instance: false }
      false | true  | nil     | { show_built_in: false, show_instance: false, activate_group: true,  activate_built_in: false, activate_instance: false }
      true  | false | 'group' | { show_built_in: true,  show_instance: true,  activate_group: true,  activate_built_in: false, activate_instance: false }
      false | false | 'group' | { show_built_in: false, show_instance: true,  activate_group: true,  activate_built_in: false, activate_instance: false }
    end
    # rubocop:enable Layout/LineLength

    with_them do
      it { is_expected.to eq(expected) }
    end
  end

  describe '#project_security_dashboard_config' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:jira_integration) do
      create(:jira_integration, project: project, vulnerabilities_enabled: true,
        project_key: 'GV', vulnerabilities_issuetype: '10000')
    end

    let_it_be(:dismissal_descriptions_json) do
      Gitlab::Json.parse(fixture_file('vulnerabilities/dismissal_descriptions.json', dir: 'ee')).to_json
    end

    let(:user) { build_stubbed(:user) }

    subject(:config) { helper.project_security_dashboard_config(project) }

    before do
      stub_licensed_features(jira_vulnerabilities_integration: true)
      allow(helper).to receive_messages(current_user: user, can?: true)

      allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?)
        .with(project)
        .and_return(false)
    end

    context 'with a custom role that can dismiss but not admin vulnerabilities' do
      let_it_be(:user) { create(:user) }
      let_it_be(:role) { create(:member_role, :guest, :dismiss_vulnerability, namespace: group) }

      before_all do
        create(:group_member, :guest, user: user, source: group, member_role: role)
      end

      before do
        stub_licensed_features(custom_roles: true, security_dashboard: true, jira_vulnerabilities_integration: true)
        allow(helper).to receive(:can?).and_call_original
      end

      it 'sends only the status permissions the user has' do
        expect(config).to include(
          can_admin_vulnerability: 'false',
          can_confirm_vulnerability: 'false',
          can_resolve_vulnerability: 'false',
          can_revert_vulnerability: 'false',
          can_dismiss_vulnerability: 'true'
        )
      end
    end

    context 'with a custom role that can update severity but not admin vulnerabilities' do
      let_it_be(:user) { create(:user) }
      let_it_be(:role) { create(:member_role, :guest, :update_vulnerability_severity, namespace: group) }

      before_all do
        create(:group_member, :guest, user: user, source: group, member_role: role)
      end

      before do
        stub_licensed_features(custom_roles: true, security_dashboard: true, jira_vulnerabilities_integration: true)
        allow(helper).to receive(:can?).and_call_original
      end

      it 'sends the severity permission without admin_vulnerability' do
        expect(config).to include(
          can_admin_vulnerability: 'false',
          can_update_vulnerability_severity: 'true'
        )
      end
    end

    context 'for project with third party offers hidden' do
      before do
        allow(::Gitlab::CurrentSettings.current_application_settings)
          .to receive(:hide_third_party_offers?).and_return(true)
      end

      it { is_expected.to include(hide_third_party_offers: 'true') }
    end

    context 'for project without vulnerabilities' do
      let(:expected_value) do
        {
          has_vulnerabilities: 'false',
          has_jira_vulnerabilities_integration_enabled: 'true',
          empty_state_svg_path: start_with('/assets/illustrations/empty-state/empty-secure-md'),
          operational_configuration_path: new_project_security_policy_path(project),
          project_security_vulnerabilities_path: helper.project_security_vulnerability_report_index_path(project),
          security_dashboard_empty_svg_path: start_with('/assets/illustrations/empty-state/empty-secure-md'),
          project: { id: project.id, name: project.name },
          project_full_path: project.full_path,
          project_public: 'false',
          no_vulnerabilities_svg_path: start_with('/assets/illustrations/empty-state/empty-search-md-'),
          security_configuration_path: end_with('/configuration'),
          can_admin_vulnerability: 'true',
          can_confirm_vulnerability: 'true',
          can_resolve_vulnerability: 'true',
          can_revert_vulnerability: 'true',
          can_dismiss_vulnerability: 'true',
          can_update_vulnerability_severity: 'true',
          new_vulnerability_path: end_with('/security/vulnerabilities/new'),
          dismissal_descriptions: dismissal_descriptions_json,
          hide_third_party_offers: 'false',
          show_retention_alert: 'false'
        }
      end

      it { is_expected.to match(expected_value) }
    end

    context 'for project with vulnerabilities' do
      let_it_be(:vulnerability) { create(:vulnerability, project: project) }
      let(:scanner) { vulnerability.vulnerability_finding.scanner }

      let(:base_values) do
        vulnerabilities_export = "/api/v4/security/projects/#{project.id}/vulnerability_exports"

        {
          has_vulnerabilities: 'true',
          has_jira_vulnerabilities_integration_enabled: 'true',
          project: { id: project.id, name: project.name },
          project_full_path: project.full_path,
          project_public: 'false',
          vulnerabilities_export_endpoint: vulnerabilities_export,
          vulnerabilities_pdf_export_endpoint: "#{vulnerabilities_export}?export_format=pdf",
          no_vulnerabilities_svg_path: start_with('/assets/illustrations/empty-state/empty-search-md-'),
          empty_state_svg_path: start_with('/assets/illustrations/empty-state/empty-secure-md'),
          operational_configuration_path: new_project_security_policy_path(project),
          security_dashboard_empty_svg_path: start_with('/assets/illustrations/empty-state/empty-secure-md'),
          project_security_vulnerabilities_path: helper.project_security_vulnerability_report_index_path(project),
          new_project_pipeline_path: "/#{project.full_path}/-/pipelines/new",
          scanners: [{
            id: scanner.id,
            vendor: scanner.vendor,
            report_type: vulnerability.report_type.upcase,
            name: scanner.name,
            external_id: scanner.external_id
          }].to_json,
          can_admin_vulnerability: 'true',
          can_confirm_vulnerability: 'true',
          can_resolve_vulnerability: 'true',
          can_revert_vulnerability: 'true',
          can_dismiss_vulnerability: 'true',
          can_update_vulnerability_severity: 'true',
          can_view_false_positive: 'false',
          security_configuration_path: kind_of(String),
          new_vulnerability_path: end_with('/security/vulnerabilities/new'),
          dismissal_descriptions: dismissal_descriptions_json,
          hide_third_party_offers: 'false',
          show_retention_alert: 'false',
          vulnerability_quota: {
            critical: 'true',
            exceeded: 'false',
            full: 'false'
          },
          validity_checks_enabled: 'false',
          manage_duo_settings_path: "/#{project.full_path}/edit#js-gitlab-duo-settings",
          scan_profiles_path: "/#{project.full_path}/-/security/configuration?tab=automated-triage-and-remediation",
          experiment_features_enabled: 'false',
          duo_agent_platform_available: 'false',
          duo_sast_fp_detection_enabled: 'false',
          duo_vulnerability_context_analysis_enabled: 'false'
        }
      end

      before do
        allow(Vulnerabilities::Quota).to receive(:new).with(project).and_return(
          instance_double(Vulnerabilities::Quota, full?: false, critical?: true, exceeded?: false)
        )
      end

      context 'with related_url_root set' do
        let(:relative_url) { '/gitlab' }
        let(:expected_path) { "#{relative_url}/api/v4/security/projects/#{project.id}/vulnerability_exports" }
        let(:expected_value) do
          base_values.merge(
            vulnerabilities_export_endpoint: expected_path,
            vulnerabilities_pdf_export_endpoint: "#{expected_path}?export_format=pdf"
          )
        end

        before do
          stub_config_setting(relative_url_root: relative_url)
        end

        it { is_expected.to match(expected_value) }
      end

      context 'without pipeline' do
        before do
          allow(project).to receive(:vulnerability_statistic).and_return(nil)
        end

        it { is_expected.to match(base_values) }
      end

      context 'when experiment features enabled' do
        before do
          allow(project.root_ancestor)
            .to receive(:experiment_features_enabled)
                  .and_return(true)
        end

        it 'sets the experiment_features_enabled to true' do
          expect(config[:experiment_features_enabled]).to eq('true')
        end
      end

      context 'when SAST false positive detection is enabled for the project' do
        before do
          allow(project).to receive(:duo_sast_fp_detection_enabled).and_return(true)
        end

        it 'sets duo_sast_fp_detection_enabled to true' do
          expect(config[:duo_sast_fp_detection_enabled]).to eq('true')
        end
      end

      context 'when Vulnerability Context Flow is enabled for the project' do
        before do
          allow(project.project_setting).to receive(:duo_vulnerability_context_analysis_enabled).and_return(true)
        end

        it 'sets duo_vulnerability_context_analysis_enabled to true' do
          expect(config[:duo_vulnerability_context_analysis_enabled]).to eq('true')
        end
      end

      context 'with security pipeline' do
        let(:pipeline_created_at) { '1881-05-19T00:00:00Z' }
        let(:pipeline) { build_stubbed(:ci_pipeline, project: project, created_at: pipeline_created_at) }
        let(:pipeline_values) do
          {
            pipeline: {
              id: pipeline.id,
              path: "/#{project.full_path}/-/pipelines/#{pipeline.id}",
              created_at: pipeline_created_at,
              has_warnings: 'true',
              has_errors: 'false',
              security_builds: {
                failed: {
                  count: 0,
                  path: "/#{project.full_path}/-/pipelines/#{pipeline.id}/failures"
                }
              }
            }
          }
        end

        before do
          allow(project)
            .to receive_messages(
              vulnerability_statistic: instance_double(Vulnerabilities::Statistic, pipeline: pipeline),
              latest_ingested_sbom_pipeline: nil
            )
          allow(pipeline).to receive_messages(
            has_security_report_ingestion_warnings?: true,
            has_security_report_ingestion_errors?: false
          )
        end

        it { is_expected.to match(base_values.merge!(pipeline_values)) }

        context 'with sbom pipeline' do
          let(:sbom_pipeline_created_at) { '1981-07-19T00:00:00Z' }
          let(:sbom_pipeline) { build_stubbed(:ci_pipeline, project: project, created_at: sbom_pipeline_created_at) }
          let(:sbom_pipeline_values) do
            {
              sbom_pipeline: {
                id: sbom_pipeline.id,
                path: "/#{project.full_path}/-/pipelines/#{sbom_pipeline.id}",
                created_at: sbom_pipeline_created_at,
                has_warnings: '',
                has_errors: 'true'
              }
            }
          end

          before do
            allow(project).to receive(:latest_ingested_sbom_pipeline).and_return(sbom_pipeline)
            allow(sbom_pipeline).to receive(:has_sbom_report_ingestion_errors?).and_return(true)
          end

          it { is_expected.to match(base_values.merge(sbom_pipeline_values, pipeline_values)) }
        end
      end

      context 'with validity checks configuration' do
        context 'when project has validity checks enabled' do
          before do
            security_setting = instance_double(ProjectSecuritySetting, validity_checks_enabled: true)
            allow(project).to receive(:security_setting).and_return(security_setting)
          end

          it { is_expected.to include(validity_checks_enabled: 'true') }
        end

        context 'when project has validity checks disabled' do
          before do
            security_setting = instance_double(ProjectSecuritySetting, validity_checks_enabled: false)
            allow(project).to receive(:security_setting).and_return(security_setting)
          end

          it { is_expected.to include(validity_checks_enabled: 'false') }
        end

        context 'when project has no security setting' do
          before do
            allow(project).to receive(:security_setting).and_return(nil)
          end

          it { is_expected.to include(validity_checks_enabled: 'false') }
        end
      end

      context 'with default branch context' do
        let_it_be(:default_branch_context) do
          create(
            :security_project_tracked_context,
            :default,
            project: project,
            context_name: project.default_branch_or_main,
            context_type: :branch
          )
        end

        it 'sets expected data for default_branch_context' do
          context_data = Gitlab::Json.parse(config[:default_branch_context])

          expect(context_data).to include(
            'id' => default_branch_context.id.to_s,
            'name' => default_branch_context.context_name,
            'ref_type' => default_branch_context.context_type
          )
        end

        context 'when vulnerabilities_across_contexts feature flag is disabled' do
          before do
            stub_feature_flags(vulnerabilities_across_contexts: false)
          end

          it { is_expected.not_to include(:default_branch_context) }
        end
      end

      context 'when root_ancestor is nil' do
        before do
          allow(project).to receive(:root_ancestor).and_return(nil)
        end

        it 'returns false for experiment_features_enabled' do
          expect(config[:experiment_features_enabled]).to eq('false')
        end
      end
    end
  end

  describe '#show_discover_project_security?' do
    using RSpec::Parameterized::TableSyntax

    let(:user) { build_stubbed(:user) }

    where(
      gitlab_com?: [true, false],
      user?: [true, false],
      security_dashboard_feature_available?: [true, false],
      can_admin_namespace?: [true, false]
    )

    with_them do
      it 'returns the expected value' do
        allow(::Gitlab).to receive(:com?) { gitlab_com? }
        allow(helper).to receive(:current_user) { user? ? user : nil }
        allow(project).to receive(:feature_available?) { security_dashboard_feature_available? }
        allow(helper).to receive(:can?) { can_admin_namespace? }

        expected_value = user? && gitlab_com? && !security_dashboard_feature_available? && can_admin_namespace?

        expect(helper.show_discover_project_security?(project)).to eq(expected_value)
      end
    end
  end

  describe '#project_permissions_settings' do
    using RSpec::Parameterized::TableSyntax

    before do
      stub_application_setting(spp_repository_pipeline_access: false, lock_spp_repository_pipeline_access: false)
    end

    let(:expected_settings) do
      { requirementsAccessLevel: 20, securityAndComplianceAccessLevel: 10 }
    end

    subject { helper.project_permissions_settings(project) }

    it { is_expected.to include(expected_settings) }

    context 'for cveIdRequestEnabled' do
      where(:project_attrs, :expected) do
        [:public]   | true
        [:internal] | false
        [:private]  | false
      end

      with_them do
        let(:project) do
          build(:project, *project_attrs).tap { |p| p.project_setting.cve_id_request_enabled = true }
        end

        subject(:settings) { helper.project_permissions_settings(project) }

        it 'has the correct cveIdRequestEnabled value' do
          expect(settings[:cveIdRequestEnabled]).to eq(expected)
        end
      end
    end

    describe 'sppRepositoryPipelineAccess' do
      it { is_expected.to include(sppRepositoryPipelineAccess: true) }

      context 'when the setting is disabled' do
        before do
          project.project_setting.update!(spp_repository_pipeline_access: false)
        end

        it { is_expected.to include(sppRepositoryPipelineAccess: false) }
      end
    end

    describe 'pipelineExecutionPolicyBotAccessEnabled' do
      it { is_expected.to include(pipelineExecutionPolicyBotAccessEnabled: false) }

      context 'when the setting is enabled' do
        before do
          project.project_setting.update!(pipeline_execution_policy_bot_access_enabled: true)
        end

        it { is_expected.to include(pipelineExecutionPolicyBotAccessEnabled: true) }
      end
    end

    describe 'pipelineExecutionPolicyBotAccessFilePatterns' do
      it { is_expected.to include(pipelineExecutionPolicyBotAccessFilePatterns: []) }

      context 'when patterns are set' do
        before do
          project.project_setting.update!(
            pipeline_execution_policy_bot_access_enabled: true,
            pipeline_execution_policy_bot_access_file_patterns: ['ci/**/*.yml']
          )
        end

        it { is_expected.to include(pipelineExecutionPolicyBotAccessFilePatterns: ['ci/**/*.yml']) }
      end
    end
  end

  describe '#project_permissions_panel_data' do
    using RSpec::Parameterized::TableSyntax

    # A real record rather than a double: the readiness gate checks a feature flag with the
    # user as the actor, which needs a flipper_id.
    let(:user) { build_stubbed(:user) }
    let(:expected_data) do
      { requirementsAvailable: false, sppRepositoryPipelineAccessLocked: false, policySettingsAvailable: false }
    end

    subject(:data) { helper.project_permissions_panel_data(project) }

    before do
      allow(helper).to receive_messages(current_user: user, can?: false)
    end

    it { is_expected.to include(expected_data) }

    context "if in Gitlab.com" do
      where(is_gitlab_com: [true, false])
      with_them do
        before do
          allow(Gitlab).to receive(:com?).and_return(is_gitlab_com)
        end

        it 'sets requestCveAvailable to the correct value' do
          expect(data[:requestCveAvailable]).to eq(is_gitlab_com)
        end
      end
    end

    describe 'policy settings' do
      describe 'policySettingsAvailable' do
        where(:licensed_feature, :policy_project_exists, :result) do
          true  | true  | true
          true  | false | false
          false | true  | false
          false | false | false
        end

        with_them do
          before do
            stub_licensed_features(security_orchestration_policies: licensed_feature)
            allow(::Security::OrchestrationPolicyConfiguration)
              .to receive(:policy_management_project?).with(project).and_return(policy_project_exists)
          end

          it { is_expected.to include(policySettingsAvailable: result) }
        end
      end

      context 'when sppRepositoryPipelineAccessLocked is locked' do
        before do
          stub_application_setting(lock_spp_repository_pipeline_access: true)
        end

        it { is_expected.to include(sppRepositoryPipelineAccessLocked: true) }
      end

      describe 'botAccessSettingsAvailable' do
        context 'when not licensed' do
          it { is_expected.to include(botAccessSettingsAvailable: false) }
          it { is_expected.not_to include(:botAccessGroupId) }
          it { is_expected.not_to include(:botAccessRootGroupId) }
        end

        context 'when licensed' do
          before do
            stub_licensed_features(security_orchestration_policies: true)
          end

          it { is_expected.to include(botAccessSettingsAvailable: true) }
          it { is_expected.to include(:botAccessGroupId) }
          it { is_expected.to include(:botAccessRootGroupId) }

          describe 'botAccessGroupId' do
            it { is_expected.to include(botAccessGroupId: nil) }

            context 'when a group is set' do
              let(:group) { root_group }

              before do
                project.project_setting.update!(pipeline_execution_policy_bot_access_group_id: group.id)
              end

              it { is_expected.to include(botAccessGroupId: group.id) }
            end
          end

          describe 'botAccessRootGroupId' do
            context 'when project is in a group' do
              let(:group) { root_group }
              let(:project) { group_project }

              it { is_expected.to include(botAccessRootGroupId: group.id) }
            end

            context 'when project is in a personal namespace' do
              let(:project) { personal_project }

              it { is_expected.to include(botAccessRootGroupId: nil) }
            end
          end
        end
      end
    end

    describe 'Secrets Manager settings' do
      it { is_expected.to include(projectId: project.id) }

      describe 'topLevelGroupFullPath' do
        context 'when project belongs to a group' do
          let(:group) { root_group }
          let(:project) { group_project }

          it { is_expected.to include(topLevelGroupFullPath: group.full_path) }
        end

        context 'when project belongs to a personal namespace' do
          let(:project) { personal_project }

          it { is_expected.to include(topLevelGroupFullPath: '') }
        end
      end

      describe 'isSecretsManagerAvailable' do
        # Availability AND combinations (license + FF + enrollment) are covered
        # in availability_spec.rb. Here we just verify the helper key reflects
        # the combination of Availability and the :read_project_secrets_manager
        # policy check (which also gates entitlement state, e.g. trial_eligible).
        where(:available, :can_read, :expected) do
          [
            [true,  true,  true],
            [true,  false, false],
            [false, true,  false],
            [false, false, false]
          ]
        end

        with_them do
          before do
            allow(SecretsManagement::Availability).to receive(:for_project?)
              .with(project).and_return(available)
            allow(helper).to receive(:can?).with(user, :read_project_secrets_manager, project)
              .and_return(can_read)
          end

          it { is_expected.to include(isSecretsManagerAvailable: expected) }
        end
      end

      describe 'canManageSecretsManager' do
        before do
          stub_licensed_features(native_secrets_management: true)
        end

        context 'when current user is authorized to manage the secrets manager' do
          before do
            allow(helper).to receive(:can?).with(user, :admin_project_secrets_manager, project).and_return(true)
          end

          it { is_expected.to include(canManageSecretsManager: true) }
        end

        context 'when current user is not authorized to manage the secrets manager' do
          before do
            allow(helper).to receive(:can?).with(user, :admin_project_secrets_manager, project).and_return(false)
          end

          it { is_expected.to include(canManageSecretsManager: false) }
        end
      end
    end
  end

  describe '#project_ai_governance_settings_data', feature_category: :ai_governance do
    let_it_be_with_reload(:group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, group: group) }
    let_it_be(:owner) { create(:user, owner_of: project) }
    let(:user) { owner }

    subject(:data) { helper.project_ai_governance_settings_data(project) }

    before do
      allow(helper).to receive(:current_user).and_return(user)
    end

    it 'returns the form configuration without lock values', :aggregate_failures do
      expect(data).to include(
        ai_governance_enabled: project.ai_governance_enabled.to_s,
        ai_audit_events_storage_enabled: project.ai_audit_events_storage_enabled.to_s,
        ai_governance_dap_dashboard_enabled: 'false',
        ai_governance_external_agents_dashboard_enabled: 'false',
        ai_governance_mcp_auditing_enabled: 'false',
        can_update_ai_audit_events_storage: 'true',
        can_lock: 'false',
        param_key: 'project',
        update_path: "/#{project.full_path}/-/settings/secure/ai_governance"
      )
      expect(data).not_to include(
        :lock_ai_governance_enabled,
        :lock_ai_audit_events_storage_enabled,
        :lock_ai_governance_dap_dashboard_enabled,
        :lock_ai_governance_external_agents_dashboard_enabled,
        :lock_ai_governance_mcp_auditing_enabled
      )
    end

    it 'returns the current sub-setting values' do
      project.project_setting.update!(ai_governance_mcp_auditing_enabled: true)

      expect(data).to include(ai_governance_mcp_auditing_enabled: 'true')
    end

    it 'returns cascading settings as JSON for each setting', :aggregate_failures do
      %i[
        ai_governance_cascading_settings
        ai_audit_events_storage_cascading_settings
        ai_governance_dap_dashboard_cascading_settings
        ai_governance_external_agents_dashboard_cascading_settings
        ai_governance_mcp_auditing_cascading_settings
      ].each do |key|
        expect(Gitlab::Json.parse(data[key]))
          .to include('locked_by_ancestor' => false, 'locked_by_application_setting' => false)
      end
    end

    context 'when the user is a security manager' do
      let(:user) { create(:user, security_manager_of: project) }

      it { is_expected.to include(can_update_ai_audit_events_storage: 'true') }
    end

    context 'when the user is a maintainer' do
      let(:user) { create(:user, maintainer_of: project) }

      it { is_expected.to include(can_update_ai_audit_events_storage: 'false') }
    end

    context 'when the group locks the settings' do
      before do
        group.namespace_settings.update!(
          ai_governance_enabled: true,
          lock_ai_governance_enabled: true,
          ai_audit_events_storage_enabled: true,
          lock_ai_audit_events_storage_enabled: true
        )
      end

      it 'marks both settings as locked by the group', :aggregate_failures do
        expect(Gitlab::Json.parse(data[:ai_governance_cascading_settings]))
          .to include('locked_by_ancestor' => true, 'ancestor_namespace' => include('full_name' => group.name))
        expect(Gitlab::Json.parse(data[:ai_audit_events_storage_cascading_settings]))
          .to include('locked_by_ancestor' => true)
      end
    end
  end

  describe '#gitlab_duo_settings_data' do
    # A real record rather than a double: the readiness gate checks a feature flag with the
    # user as the actor, which needs a flipper_id.
    let(:user) { build_stubbed(:user) }
    let(:expected_data) do
      { duoFeaturesEnabled: true,
        licensedAiFeaturesAvailable: false,
        duoFeaturesLocked: false,
        initialDuoRemoteFlowsAvailability: true,
        initialDuoFoundationalFlowsAvailability: true,
        initialDuoScheduledTriggersAvailability: true,
        initialDuoSastFalsePositiveDetectionEnabled: false,
        initialDuoSastVrWorkflowEnabled: false,
        ultimateFeaturesAvailable: false,
        initialToolApprovalForSessionEnabled: false,
        toolApprovalForSessionLocked: false,
        duoAutoModeAvailable: true,
        initialDuoAutoModeEnabled: false,
        duoAutoModeLocked: false,
        dapSessionTrackingAvailable: false,
        initialDapSessionTrackingEnabled: false,
        aiAuditEventsStorageAvailable: true,
        duoOrbit: {},
        duoMcp: {},
        visibleSettings: [] }
    end

    subject(:data) { helper.gitlab_duo_settings_data(project) }

    before do
      allow(helper).to receive_messages(current_user: user, can?: false)
      allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).with(project).and_return(true)
    end

    it { is_expected.to include(expected_data) }

    context 'when the duo_auto_mode feature flag is disabled' do
      before do
        stub_feature_flags(duo_auto_mode: false)
      end

      it { is_expected.to include(duoAutoModeAvailable: false) }
    end

    context 'when the project setting is enabled' do
      before do
        project.project_setting.update!(duo_auto_mode_enabled: true)
      end

      it { is_expected.to include(initialDuoAutoModeEnabled: true) }
    end

    context 'when the setting is locked by an ancestor' do
      before do
        allow(project.project_setting).to receive(:duo_auto_mode_enabled_locked?).and_return(true)
      end

      it { is_expected.to include(duoAutoModeLocked: true) }
    end

    context 'when scheduled triggers are turned off for the project' do
      before do
        project.project_setting.update!(duo_scheduled_triggers_enabled: false)
      end

      it { is_expected.to include(initialDuoScheduledTriggersAvailability: false) }
    end

    describe 'duo_scheduled_triggers_cascading_settings' do
      subject(:cascading) { data[:duo_scheduled_triggers_cascading_settings] }

      it 'reports the setting as unlocked' do
        expect(cascading).to include(locked_by_ancestor: false, locked_by_application_setting: false)
      end

      context 'when an ancestor locked the setting' do
        before do
          allow(project.project_setting)
            .to receive(:duo_scheduled_triggers_enabled_locked_by_ancestor?).and_return(true)
        end

        it 'names the ancestor the user has to go to' do
          expect(cascading).to include(
            locked_by_ancestor: true,
            ancestor_namespace: { full_name: project.parent.name, path: anything }
          )
        end
      end
    end

    describe 'duoReadiness' do
      before do
        allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(true)
      end

      context 'when the user cannot configure Duo settings' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(false)
        end

        it 'is skipped, so the settings page pays for none of the readiness reads' do
          expect(::Ai::DuoWorkflow::ProjectReadiness).not_to receive(:new)

          expect(data[:duoReadiness]).to eq({})
        end
      end

      context 'when Amazon Q is connected in place of Duo' do
        before do
          allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
        end

        it 'is skipped' do
          expect(::Ai::DuoWorkflow::ProjectReadiness).not_to receive(:new)

          expect(data[:duoReadiness]).to eq({})
        end
      end

      context 'when the card will render' do
        it 'exposes the state and paths the status rows need' do
          expect(data[:duoReadiness])
            .to include(:platformEnabled, :isSaas, :groupSettingsPath, :adminSettingsPath,
              :runnersPath, :agentConfigPresent, :agentConfigPath,
              :agentConfigMergeRequestPath, :agentConfigWorkflowId, :generateAvailable,
              :repositoryEmpty, :canGenerate, :generatePath, :rootGroupName, :foundationalFlows,
              :foundationalAgents)
        end

        it 'lists no foundational flows or agents for a project outside a group' do
          expect(::Ai::DuoSettings::FoundationalFlowsPresenter).not_to receive(:new)
          expect(::Ai::DuoSettings::FoundationalAgentsPresenter).not_to receive(:new)

          expect(data[:duoReadiness]).to include(rootGroupName: nil, foundationalFlows: [], foundationalAgents: nil)
        end

        it 'links an instance administrator to the admin Duo settings' do
          allow(helper).to receive(:can?).with(user, :admin_all_resources).and_return(true)

          expect(data[:duoReadiness]).to include(adminSettingsPath: helper.admin_gitlab_duo_path)
        end

        it 'does not run the runner scan, which the runner row loads through GraphQL' do
          expect(data[:duoReadiness]).not_to include(:runnerAvailable, :usableRunnerType)
        end

        # The client appends ?tab= from usableRunnerType.
        it 'points at the runners settings section without picking a tab' do
          expect(data[:duoReadiness][:runnersPath])
            .to eq("/#{project.full_path}/-/settings/ci_cd#js-runners-settings")
        end
      end

      context 'when the project belongs to a group' do
        let(:project) { group_project }
        let(:readiness_card_enabled) { true }
        let(:flow) do
          instance_double(::Ai::Catalog::FoundationalFlow, translated_display_name: 'Code Review',
            foundational_flow_reference: 'code_review/v1')
        end

        let(:agent_statuses) do
          [{ reference: 'planner_agent', name: 'Planner', description: 'Plans the work', enabled: nil }]
        end

        before do
          stub_saas_features(gitlab_com_subscriptions: true)
          allow(::Ai::DuoSettings::FoundationalFlowsPresenter).to receive(:new).with(root_group).and_return(
            instance_double(::Ai::DuoSettings::FoundationalFlowsPresenter,
              readiness_card_enabled?: readiness_card_enabled, selected_flows: [flow])
          )
          allow(::Ai::DuoSettings::FoundationalAgentsPresenter).to receive(:new)
            .with(root_group, current_user: user).and_return(
              instance_double(::Ai::DuoSettings::FoundationalAgentsPresenter,
                readiness_card_enabled?: readiness_card_enabled, selected_statuses: agent_statuses)
            )
        end

        it 'lists the foundational flows the top-level group picked, read-only' do
          expect(data[:duoReadiness]).to include(
            rootGroupName: root_group.name,
            foundationalFlows: [{ name: 'Code Review', reference: 'code_review/v1' }]
          )
        end

        it 'lists the foundational agents the top-level group turned on, read-only' do
          expect(data[:duoReadiness]).to include(
            foundationalAgents: [{ name: 'Planner', reference: 'planner_agent' }]
          )
        end

        context 'when the top-level group turned no agent on' do
          let(:agent_statuses) { [] }

          it 'sends an empty list, which the card reports as none' do
            expect(data[:duoReadiness]).to include(foundationalAgents: [])
          end
        end

        context 'when the group readiness card is off for the top-level group' do
          let(:readiness_card_enabled) { false }

          it 'lists no foundational flows or agents' do
            expect(data[:duoReadiness]).to include(foundationalFlows: [], foundationalAgents: nil)
          end
        end

        context 'on a self-managed instance, where the administrator picks the agents' do
          before do
            stub_saas_features(gitlab_com_subscriptions: false)
          end

          it 'lists no foundational agents' do
            expect(::Ai::DuoSettings::FoundationalAgentsPresenter).not_to receive(:new)

            expect(data[:duoReadiness]).to include(foundationalAgents: nil)
          end
        end
      end

      context 'when the Agent Platform is off above the project' do
        before do
          allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?)
            .with(project).and_return(false)
        end

        it 'reports the platform as off' do
          expect(data[:duoReadiness]).to include(platformEnabled: false)
        end
      end

      context 'when Duo is turned off for the project' do
        before do
          project.project_setting.update!(duo_features_enabled: false)
        end

        it 'keeps the readiness data, so the card can offer to turn Duo back on' do
          expect(data[:duoReadiness]).to include(:platformEnabled)
        end
      end
    end

    describe 'duoOrbit' do
      let(:orbit_root_group) { root_group }
      let(:orbit_project) { group_project }

      let(:project) { orbit_project }

      context 'when the user cannot configure Duo settings' do
        before do
          allow(::Analytics::KnowledgeGraph).to receive(:enabled_for?).with(user).and_return(true)
          stub_licensed_features(orbit: true)
        end

        it 'is empty' do
          expect(data[:duoOrbit]).to eq({})
        end
      end

      context 'when Amazon Q is connected in place of Duo' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(true)
          allow(::Analytics::KnowledgeGraph).to receive(:enabled_for?).with(user).and_return(true)
          stub_licensed_features(orbit: true)
          allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
        end

        it 'is skipped' do
          expect(data[:duoOrbit]).to eq({})
        end
      end

      context 'when the card will render' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(true)
        end

        context 'when the knowledge graph is not available for the user' do
          before do
            allow(::Analytics::KnowledgeGraph).to receive(:enabled_for?).with(user).and_return(false)
          end

          it 'is empty' do
            expect(data[:duoOrbit]).to eq({})
          end
        end

        context 'when the knowledge graph is available' do
          before do
            allow(::Analytics::KnowledgeGraph).to receive(:enabled_for?).with(user).and_return(true)
            stub_licensed_features(orbit: true)
          end

          context 'for a personal project' do
            let(:project) { personal_project }

            it 'is empty, because Orbit is enabled per root group' do
              expect(data[:duoOrbit]).to eq({})
            end
          end

          context 'when the root group has no Orbit license' do
            before do
              stub_licensed_features(orbit: false)
            end

            it 'is empty' do
              expect(data[:duoOrbit]).to eq({})
            end

            context 'when on SaaS and the root group has an active orbit_promo add-on',
              :saas_gitlab_com_subscriptions do
              before do
                create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: orbit_root_group)
              end

              it 'exposes the state for the Orbit row' do
                expect(data[:duoOrbit]).to include(rootGroupPath: orbit_root_group.full_path)
              end
            end
          end

          it 'exposes the state for the Orbit row' do
            expect(data[:duoOrbit]).to eq(
              enabled: false,
              canEnable: false,
              canStartTrial: false,
              rootGroupPath: orbit_root_group.full_path,
              graphPath: dashboard_orbit_path,
              settingsPath: group_settings_orbit_path(orbit_root_group)
            )
          end

          it 'reports an enabled root namespace' do
            allow(project).to receive(:knowledge_graph_indexing_enabled?).and_return(true)

            expect(data[:duoOrbit][:enabled]).to be(true)
          end

          context 'when the user can update the root group knowledge-graph setting' do
            before do
              allow(helper).to receive(:can?)
                .with(user, :update_knowledge_graph_setting, orbit_root_group).and_return(true)
            end

            it 'allows enabling from the row' do
              expect(data[:duoOrbit][:canEnable]).to be(true)
            end
          end

          context 'when the user can start an Orbit trial for the root group' do
            before do
              allow(helper).to receive(:can?)
                .with(user, :start_orbit_trial, orbit_root_group).and_return(true)
            end

            it 'allows starting a trial from the row' do
              expect(data[:duoOrbit][:canStartTrial]).to be(true)
            end
          end
        end
      end
    end

    describe 'duoMcp' do
      context 'when the user cannot configure Duo settings' do
        before do
          allow(helper).to receive(:can?)
            .with(user, :read_ai_catalog_mcp_server, project).and_return(true)
        end

        it 'is skipped' do
          expect(data[:duoMcp]).to eq({})
        end
      end

      context 'when Amazon Q is connected in place of Duo' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(true)
          allow(helper).to receive(:can?)
            .with(user, :read_ai_catalog_mcp_server, project).and_return(true)
          allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
        end

        it 'is skipped' do
          expect(data[:duoMcp]).to eq({})
        end
      end

      context 'when the card will render' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(true)
        end

        it 'is empty when the user cannot read MCP servers' do
          expect(data[:duoMcp]).to eq({})
        end

        context 'when the user can read MCP servers' do
          before do
            allow(helper).to receive(:can?)
              .with(user, :read_ai_catalog_mcp_server, project).and_return(true)
          end

          # The count itself loads after first paint through the duoMcpServersCount
          # GraphQL field, so the row state here is only the destination path.
          it 'exposes the servers path and no count' do
            expect(data[:duoMcp]).to eq(
              serversPath: project_automate_mcp_servers_path(project)
            )
          end
        end
      end
    end

    describe 'visibleSettings' do
      context 'when the user can update Duo settings' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(true)
        end

        it "is ['all'] so every Duo setting is shown" do
          expect(data[:visibleSettings]).to eq(['all'])
        end
      end

      context 'when the user can update sec AI workflow settings' do
        before do
          allow(helper).to receive(:can?).with(user, :update_duo_setting, project).and_return(false)
          allow(helper).to receive(:can?)
            .with(user, :update_sec_ai_workflow_settings, project).and_return(true)
        end

        it 'includes all sec AI workflow settings' do
          expect(data[:visibleSettings]).to eq(%w[duoSastVrWorkflowEnabled duoSastFalsePositiveDetectionEnabled
            duoSecretDetectionFpEnabled])
        end
      end

      context 'when the user has neither permission' do
        it 'is empty' do
          expect(data[:visibleSettings]).to eq([])
        end
      end
    end

    context 'when root ancestor has :ai_features license' do
      before do
        allow(project.root_ancestor).to receive(:licensed_feature_available?).with(:ai_features).and_return(true)
      end

      it 'includes ultimateFeaturesAvailable as true' do
        expect(data[:ultimateFeaturesAvailable]).to be(true)
      end
    end

    context 'when root ancestor does not have :ai_features license' do
      before do
        allow(project.root_ancestor).to receive(:licensed_feature_available?).with(:ai_features).and_return(false)
      end

      it 'includes ultimateFeaturesAvailable as false' do
        expect(data[:ultimateFeaturesAvailable]).to be(false)
      end
    end

    context "if AmazonQ is connected" do
      let_it_be_with_reload(:integration) { create(:amazon_q_integration, instance: false, project: project) }

      where(
        connected: [true, false],
        auto_review_enabled: [true, false]
      )
      with_them do
        before do
          allow(::Ai::AmazonQ).to receive(:connected?).and_return(connected)
          integration.update!(auto_review_enabled: auto_review_enabled)
        end

        it 'sets amazonQAvailable to the correct value' do
          expect(data[:amazonQAvailable]).to eq(connected)
          expect(data[:amazonQAutoReviewEnabled]).to eq(auto_review_enabled)
        end
      end
    end
  end

  describe '#approvals_app_data' do
    subject(:data) { helper.approvals_app_data(project) }

    let(:user) { instance_double(User, can_admin_all_resources?: false) }

    before do
      allow(helper).to receive_messages(current_user: user, can?: true, saml_provider_enabled_for_project?: true)
    end

    it 'returns the correct data' do
      expect(data).to include(
        project_id: project.id,
        can_edit: 'true',
        can_modify_author_settings: 'true',
        can_modify_commiter_settings: 'true',
        can_read_security_policies: 'true',
        saml_provider_enabled: 'true',
        approvals_path: expose_path(api_v4_projects_merge_request_approval_setting_path(id: project.id)),
        project_path: expose_path(api_v4_projects_path(id: project.id)),
        rules_path: expose_path(api_v4_projects_approval_rules_path(id: project.id)),
        allow_multi_rule: project.multiple_approval_rules_available?.to_s,
        eligible_approvers_docs_path:
          help_page_path('user/project/merge_requests/approvals/rules.md', anchor: 'eligible-approvers'),
        security_configuration_path: project_security_configuration_path(project),
        coverage_check_help_page_path:
          help_page_path('ci/testing/code_coverage/coverage_reporting.md',
            anchor: 'add-a-coverage-check-approval-rule'),
        group_name: project.root_ancestor.name,
        full_path: project.full_path,
        new_policy_path: expose_path(new_project_security_policy_path(project))
      )
    end
  end

  describe '#status_checks_app_data' do
    subject(:data) { helper.status_checks_app_data(project) }

    it 'returns the correct data' do
      expect(data[:data]).to eq({
        project_id: project.id,
        status_checks_path: expose_path(api_v4_projects_external_status_checks_path(id: project.id))
      })
    end
  end

  describe '#can_change_push_rule?' do
    let(:user) { build_stubbed(:user) }

    before do
      allow(helper).to receive(:current_user).and_return(user)
    end

    context 'with an organization push rule' do
      let(:push_rule) { build_stubbed(:organization_push_rule) }

      it 'returns true without a permission check' do
        expect(helper).not_to receive(:can?)

        expect(helper.can_change_push_rule?(push_rule, :reject_unsigned_commits, nil)).to be(true)
      end
    end

    context 'with a project or group push rule' do
      where(:factory, :permission_context, :allowed) do
        :push_rule       | ref(:project)    | true
        :push_rule       | ref(:project)    | false
        :group_push_rule | ref(:root_group) | true
        :group_push_rule | ref(:root_group) | false
      end

      with_them do
        let(:push_rule) { build_stubbed(factory) }

        before do
          allow(helper).to receive(:can?)
            .with(user, :change_reject_unsigned_commits, permission_context).and_return(allowed)
        end

        it 'follows the change permission for the context' do
          expect(helper.can_change_push_rule?(push_rule, :reject_unsigned_commits, permission_context)).to be(allowed)
        end
      end
    end
  end

  describe '#remote_mirror_setting_enabled?' do
    context 'when ci_cd_projects licensed feature is enabled' do
      before do
        stub_licensed_features(ci_cd_projects: true)
      end

      context 'when there are import sources' do
        before do
          allow(Gitlab::CurrentSettings).to receive(:import_sources).and_return(["gitlab"])
        end

        context 'when application setting mirror_available is enabled' do
          before do
            stub_application_setting(mirror_available: true)
          end

          it 'is true' do
            expect(helper.remote_mirror_setting_enabled?).to be_truthy
          end
        end

        context 'when application setting mirror_available is disabled' do
          let(:user) { build_stubbed(:user) }

          before do
            allow(helper).to receive(:current_user).and_return(user)
            stub_application_setting(mirror_available: false)
          end

          context 'when mirror is not available but user is admin' do
            before do
              allow(user).to receive(:can_admin_all_resources?).and_return(true)
            end

            it 'is true' do
              expect(helper.remote_mirror_setting_enabled?).to be_truthy
            end
          end

          context 'when mirror is not available and user is not admin' do
            it 'is false' do
              expect(helper.remote_mirror_setting_enabled?).to be_falsey
            end
          end
        end
      end
    end

    context 'when ci_cd_projects licensed feature is disabled' do
      before do
        stub_licensed_features(ci_cd_projects: false)
      end

      it 'is false' do
        expect(helper.remote_mirror_setting_enabled?).to be_falsey
      end
    end
  end

  describe '#http_clone_url_to_repo' do
    let(:geo_url) { 'http://localhost/geonode_url' }
    let(:geo_node) { instance_double(GeoNode, url: geo_url) }

    subject(:url) { helper.http_clone_url_to_repo(project) }

    before do
      stub_proxied_site(geo_node)

      allow(helper).to receive(:geo_proxied_http_url_to_repo).with(geo_node, project).and_return(geo_url)
    end

    it { expect(url).to eq geo_url }
  end

  describe '#ssh_clone_url_to_repo' do
    let(:geo_url) { 'git@localhost/geonode_url' }
    let(:geo_node) { instance_double(GeoNode, url: geo_url) }

    subject(:url) { helper.ssh_clone_url_to_repo(project) }

    before do
      stub_proxied_site(geo_node)

      allow(helper).to receive(:geo_proxied_ssh_url_to_repo).with(geo_node, project).and_return(geo_url)
    end

    it { expect(url).to eq geo_url }
  end

  describe '#project_transfer_app_data' do
    it 'returns expected hash' do
      expect(helper.project_transfer_app_data(project)).to eq({
        full_path: project.full_path
      })
    end
  end

  describe '#compliance_framework_data_attributes' do
    let(:user) { build_stubbed(:user) }

    where(:custom_compliance_frameworks, :has_framework, :color, :name, :description,
      :expected) do
      true  | true    | "#FF0000" | "Framework 1"   | "New framework" | ref(:data_attributes)
      false | true    | "#00FF00" | "Framework 2"   | "Another framework" | {}
      true  | false   | nil | nil | nil | {}
      false | false   | nil | nil | nil | {}
    end

    with_them do
      before do
        stub_licensed_features(custom_compliance_frameworks: custom_compliance_frameworks)

        if has_framework
          framework = create(:compliance_framework,
            color: color,
            name: name,
            description: description
          )
          create(:compliance_framework_project_setting,
            project: project, compliance_management_framework: framework)
        end

        allow(helper).to receive(:current_user).and_return(user)
      end

      let(:data_attributes) do
        {
          frameworks: [{
            compliance_framework_badge_color: color,
            compliance_framework_badge_name: name,
            compliance_framework_badge_title: description
          }]
        }
      end

      subject { helper.compliance_framework_data_attributes(project) }

      it { is_expected.to eq(expected) }
    end
  end

  describe '#pages_deployments_usage_quota_data' do
    let_it_be(:group) { create(:group) }
    let(:project) { create(:project, namespace: group) }
    let(:project2) { create(:project, namespace: group) }

    before do
      project.actual_limits.update!(active_versioned_pages_deployments_limit_by_namespace: 100)
      project2.project_setting.update!(pages_unique_domain_enabled: false)
      create(:pages_deployment, project: project, path_prefix: '/foo')
      create(:pages_deployment, project: project2, path_prefix: '/foo')
    end

    context 'when project has unique domain enabled' do
      before do
        project.project_setting.update!(pages_unique_domain_enabled: true, pages_unique_domain: 'foo123')
      end

      it 'returns expected hash' do
        expect(helper.pages_deployments_usage_quota_data(project)).to match(
          {
            full_path: project.full_path,
            project_deployments_count: 1,
            deployments_count: 1,
            deployments_limit: 100,
            domain: 'foo123.example.com',
            uses_namespace_domain: 'false'
          }
        )
      end
    end

    context 'when project has unique domain disabled' do
      before do
        project.project_setting.update!(pages_unique_domain_enabled: false)
      end

      it 'returns expected hash' do
        expect(helper.pages_deployments_usage_quota_data(project)).to match(
          {
            full_path: project.full_path,
            project_deployments_count: 1,
            deployments_count: 2,
            deployments_limit: 100,
            domain: "#{group.path}.example.com",
            uses_namespace_domain: 'true'
          }
        )
      end
    end
  end

  describe '#show_pages_parallel_deployments_error?' do
    let_it_be(:user) { build_stubbed(:user) }

    before do
      allow(helper).to receive(:current_user).and_return(user)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :update_pages, project).and_return(can_update_pages)
      stub_licensed_features(pages_multiple_versions: true)
      allow(project).to receive_messages(
        pages_parallel_deployments_limit: 2,
        pages_parallel_deployments_count: 2,
        pages_domain_level_parallel_deployments_count: 2
      )
    end

    context 'when the user can update Pages' do
      let(:can_update_pages) { true }

      it 'shows the error once the limit is reached' do
        expect(helper.show_pages_parallel_deployments_error?(project)).to be(true)
      end
    end

    context 'when the user cannot update Pages' do
      let(:can_update_pages) { false }

      it 'does not show the error' do
        expect(helper.show_pages_parallel_deployments_error?(project)).to be(false)
      end
    end
  end

  describe '#show_duo_otel_button?' do
    let(:user) { build_stubbed(:user) }
    let(:project) { build_stubbed(:project) }

    subject(:show_duo_otel_button) { helper.show_duo_otel_button?(project, user) }

    it 'delegates to the :create_duo_otel_workflow policy ability' do
      expect(helper).to receive(:can?).with(user, :create_duo_otel_workflow, project).and_return(true)

      expect(show_duo_otel_button).to be true
    end
  end

  describe '#project_general_settings_data' do
    subject(:data) { helper.project_general_settings_data(project) }

    before do
      allow(helper).to receive(:current_user).and_return(user)
    end

    context 'when the user is an admin and the size limit is licensed', :enable_admin_mode do
      let(:user) { build_stubbed(:admin) }

      before do
        stub_licensed_features(repository_size_limit: true)
        project.update!(repository_size_limit: 100.megabytes)
      end

      it 'includes the editable repository size limit data' do
        expect(data).to include(
          can_edit_repository_size_limit: 'true',
          repository_size_limit_value: 100,
          repository_size_limit_lfs_enabled: project.lfs_enabled?.to_s
        )
      end
    end

    context 'when the size limit is not licensed' do
      let(:user) { build_stubbed(:user) }

      before do
        stub_licensed_features(repository_size_limit: false)
      end

      it 'does not expose the repository size limit value' do
        expect(data).to include(
          can_edit_repository_size_limit: 'false',
          repository_size_limit_value: nil
        )
      end
    end
  end
end
