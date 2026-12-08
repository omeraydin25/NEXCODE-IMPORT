# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GroupPolicy, feature_category: :groups_and_projects do
  include AdminModeHelper
  include LoginHelpers

  using RSpec::Parameterized::TableSyntax

  def stub_group_saml_config(enabled)
    allow(::Gitlab::Auth::GroupSaml::Config).to receive_messages(enabled?: enabled)
  end

  include_context 'GroupPolicy context'
  # Can't move to GroupPolicy context because auditor trait is not present
  # outside of EE context and FOSS will fail on this
  let_it_be(:auditor) { create(:user, :auditor) }

  let(:epic_rules) do
    %i[
      read_epic
      create_epic
      admin_epic
      delete_epic
      read_confidential_epic
      read_epic_board
      read_epic_board_list
      admin_epic_board
      admin_epic_board_list
    ]
  end

  context 'when epics feature is disabled' do
    let(:current_user) { owner }

    it { expect_disallowed(*epic_rules) }
  end

  context 'when epics feature is enabled' do
    before do
      stub_licensed_features(epics: true)
    end

    context 'when user is admin' do
      let(:current_user) { admin }

      context 'when admin mode is disabled' do
        it { expect_disallowed(*epic_rules) }
      end
    end

    context 'when user is support bot' do
      let_it_be(:current_user) { create(:support_bot) }

      before do
        allow(::ServiceDesk).to receive(:supported?).and_return(true)
      end

      context 'when group has at least one project with service desk enabled' do
        let_it_be(:project_with_service_desk) do
          create(:project, group: group, service_desk_enabled: true)
        end

        it { expect_allowed(:read_epic, :read_epic_iid) }
        it { expect_disallowed(*(epic_rules - [:read_epic, :read_epic_iid])) }
      end

      context 'when group does not have projects with service desk enabled' do
        let_it_be(:project_without_service_desk) do
          create(:project, group: group, service_desk_enabled: false)
        end

        it { expect_disallowed(*epic_rules) }
      end
    end

    context 'when user is not member' do
      let(:current_user) { non_group_member }

      it { expect_disallowed(*epic_rules) }
    end

    context 'when user is anonymous' do
      let(:current_user) { nil }

      it { expect_disallowed(*epic_rules) }
    end
  end

  # The role definitions spec permits but never requires permissions derived from other ones.
  describe 'permissions derived from other permissions when their gates are open' do
    before do
      stub_licensed_features(epics: true, iterations: true, custom_fields: true, contribution_analytics: true,
        group_activity_analytics: true, cluster_deployments: true)
      group.namespace_settings.update!(duo_features_enabled: true)
    end

    context 'when user is guest' do
      let(:current_user) { guest }

      it 'allows the permissions derived from read_group' do
        expect_allowed(
          :access_duo_features,
          :read_contribution_analytics,
          :read_custom_field,
          :read_epic,
          :read_epic_board,
          :read_epic_board_list,
          :read_group_activity_analytics,
          :read_group_contribution_analytics,
          :read_iteration,
          :read_iteration_cadence
        )
      end
    end

    context 'when user is developer' do
      let(:current_user) { developer }

      it { expect_allowed(:read_cluster_environments) }
    end
  end

  describe 'govern_policy abilities' do
    let(:govern_policy_abilities) do
      [:create_govern_policy, :read_govern_policy, :update_govern_policy, :delete_govern_policy]
    end

    before do
      allow(group).to receive(:policy_store_experiment_active?).and_return(true)
    end

    context 'when user is owner' do
      let(:current_user) { owner }

      it { expect_allowed(*govern_policy_abilities) }
    end

    context 'when user is admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_allowed(*govern_policy_abilities) }
      end

      context 'when admin mode is disabled' do
        it { expect_disallowed(*govern_policy_abilities) }
      end
    end

    context 'when user is maintainer' do
      let(:current_user) { maintainer }

      it { expect_disallowed(*govern_policy_abilities) }
    end

    context 'when user is auditor' do
      let(:current_user) { auditor }

      it { expect_allowed(:read_govern_policy) }
      it { expect_disallowed(:create_govern_policy, :update_govern_policy, :delete_govern_policy) }
    end

    context 'when user is not member' do
      let(:current_user) { non_group_member }

      it { expect_disallowed(*govern_policy_abilities) }
    end

    context 'when user is anonymous' do
      let(:current_user) { nil }

      it { expect_disallowed(*govern_policy_abilities) }
    end

    context 'when policy store experiment is not active' do
      before do
        allow(group).to receive(:policy_store_experiment_active?).and_return(false)
      end

      context 'with owner role' do
        let(:current_user) { owner }

        it { expect_disallowed(*govern_policy_abilities) }
      end

      context 'with maintainer role' do
        let(:current_user) { maintainer }

        it { expect_disallowed(*govern_policy_abilities) }
      end
    end
  end

  context 'when iterations feature is disabled' do
    let(:current_user) { owner }

    before do
      stub_licensed_features(iterations: false)
    end

    it 'disallows iteration actions' do
      expect_disallowed(
        :admin_iteration_cadence,
        :create_iteration,
        :create_iteration_cadence,
        :delete_iteration,
        :read_iteration,
        :update_iteration
      )
    end
  end

  context 'when iterations feature is enabled and the group is public' do
    let_it_be(:group) { create(:group, :public, :owner_subgroup_creation_only) }

    let(:current_user) { nil }

    before do
      stub_licensed_features(iterations: true)
    end

    it 'lets a logged-out user read iterations but not change them' do
      expect_allowed(:read_iteration, :read_iteration_cadence)
      expect_disallowed(:update_iteration, :delete_iteration, :admin_iteration_cadence, :create_iteration,
        :create_iteration_cadence)
    end
  end

  context 'when user is support bot' do
    let_it_be(:current_user) { create(:support_bot) }

    subject { described_class.new(current_user, private_group) }

    before do
      allow(::ServiceDesk).to receive(:supported?).and_return(true)
      stub_licensed_features(iterations: true)
    end

    context 'when group has a project with service desk enabled' do
      let_it_be(:private_group) { create(:group, :private) }
      let_it_be(:project_with_service_desk) do
        create(:project, group: private_group, service_desk_enabled: true)
      end

      it { expect_allowed(:read_iteration, :read_iteration_cadence) }

      it 'disallows changing iterations and cadences' do
        expect_disallowed(:update_iteration, :delete_iteration, :admin_iteration_cadence, :create_iteration,
          :create_iteration_cadence)
      end

      context 'when iterations feature is disabled' do
        before do
          stub_licensed_features(iterations: false)
        end

        it { expect_disallowed(:read_iteration, :read_iteration_cadence) }
      end
    end

    context 'when group does not have projects with service desk enabled' do
      let_it_be(:private_group) { create(:group, :private) }
      let_it_be(:project_without_service_desk) do
        create(:project, group: private_group, service_desk_enabled: false)
      end

      it { expect_disallowed(:read_iteration, :read_iteration_cadence) }
    end
  end

  describe ':rollover_issues' do
    let_it_be(:automation_bot) { Users::Internal.in_organization(group.organization_id).automation_bot }

    context 'when iterations feature is disabled' do
      before do
        stub_licensed_features(iterations: false)
      end

      context 'when user is a reporter' do
        let(:current_user) { reporter }

        it { expect_disallowed(:rollover_issues) }
      end

      context 'when user is the automation bot' do
        let(:current_user) { automation_bot }

        it { expect_disallowed(:rollover_issues) }
      end
    end

    context 'when iterations feature is enabled' do
      before do
        stub_licensed_features(iterations: true)
      end

      where(role: %i[anonymous non_group_member])

      with_them do
        let(:current_user) { public_send(role) }

        it { expect_disallowed(:rollover_issues) }
      end

      context 'when user is the automation bot' do
        let(:current_user) { automation_bot }

        it { expect_allowed(:rollover_issues) }
      end
    end
  end

  context 'when custom fields are available' do
    let(:custom_field_management_permissions) do
      %i[create_custom_field update_custom_field archive_custom_field unarchive_custom_field]
    end

    before do
      stub_licensed_features(custom_fields: true)
    end

    context 'when user is a maintainer' do
      let(:current_user) { maintainer }

      it { expect_allowed(*custom_field_management_permissions) }
    end

    context 'when user is a developer' do
      let(:current_user) { developer }

      it { expect_disallowed(*custom_field_management_permissions) }
    end

    context 'when user is logged out' do
      let(:current_user) { nil }

      it { expect_disallowed(:read_custom_field) }
    end
  end

  context 'when custom fields are not available' do
    let(:current_user) { maintainer }

    before do
      stub_licensed_features(custom_fields: false)
    end

    it 'prevents reading and managing custom fields' do
      expect_disallowed(
        :read_custom_field, :create_custom_field, :update_custom_field,
        :archive_custom_field, :unarchive_custom_field
      )
    end
  end

  context 'when cluster deployments is not available' do
    let(:current_user) { maintainer }

    before do
      stub_licensed_features(cluster_deployments: false)
    end

    it { expect_disallowed(:read_cluster_environments) }
  end

  context 'when security scan profiles is not available' do
    let(:current_user) { maintainer }

    before do
      stub_licensed_features(security_scan_profiles: false)
    end

    it 'prevents security scan profiles abilities' do
      expect_disallowed(
        :apply_security_scan_profiles,
        :create_security_scan_profiles,
        :delete_security_scan_profiles,
        :read_security_scan_profiles,
        :update_security_scan_profiles
      )
    end
  end

  describe 'invite_group_members policy' do
    context 'when on saas', :saas do
      let(:policy) { :invite_group_members }
      let(:app_setting) { :disable_invite_members }

      before do
        stub_saas_features(group_disable_invite_members: true)
      end

      context 'with disable_invite_members is available in license' do
        where(:role, :group_setting, :application_setting, :allowed) do
          :owner      | false | true  | true
          :owner      | true  | true  | false
          :owner      | true  | false | false
          :admin      | true  | true  | true
        end

        with_them do
          let(:current_user) { public_send(role) }

          before do
            stub_licensed_features(disable_invite_members: true)
            stub_application_setting(app_setting => application_setting)
            allow(group).to receive(:disable_invite_members?).and_return(group_setting)
            enable_admin_mode!(current_user) if role == :admin
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end

      context 'with disable_invite_members not available in license' do
        where(:role, :group_setting, :application_setting, :allowed) do
          :owner      | true   | false | true
          :owner      | true   | true  | true
        end

        with_them do
          let(:current_user) { public_send(role) }

          before do
            stub_licensed_features(disable_invite_members: false)
            stub_application_setting(app_setting => application_setting)
            allow(group).to receive(:disable_invite_members?).and_return(group_setting)
            enable_admin_mode!(current_user) if role == :admin
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end
    end

    context 'when self-managed' do
      before do
        allow(Gitlab).to receive(:com?).and_return(false)
      end

      let(:app_setting) { :disable_invite_members }
      let(:policy) { :invite_group_members }

      context 'with disable_invite_members available in license' do
        where(:role, :setting, :admin_mode, :allowed) do
          :owner      | false | nil    | true
          :owner      | true  | nil    | false
          :admin      | false | false  | false
          :admin      | true  | false  | false
          :admin      | true  | true   | true
        end

        with_them do
          let(:current_user) { public_send(role) }

          before do
            stub_licensed_features(disable_invite_members: true)
            stub_application_setting(app_setting => setting)
            enable_admin_mode!(current_user) if admin_mode
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end

      context 'with disable_invite_members not available in license' do
        where(:role, :setting, :admin_mode, :allowed) do
          :owner      | true  | nil    | true
          :admin      | true  | false  | false
          :admin      | true  | true   | true
        end

        with_them do
          let(:current_user) { public_send(role) }

          before do
            stub_licensed_features(disable_invite_members: false)
            stub_application_setting(app_setting => setting)
            enable_admin_mode!(current_user) if admin_mode
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end
    end
  end

  describe 'modify_value_stream_dashboard_settings policy' do
    context 'when analytics dashboard is available' do
      before do
        stub_licensed_features(group_level_analytics_dashboard: true)
      end

      context 'when a sub-group is given' do
        subject { described_class.new(maintainer, subgroup) }

        it { expect_disallowed(:modify_value_stream_dashboard_settings) }
      end
    end

    context 'when analytics dashboard is not available' do
      let(:current_user) { maintainer }

      before do
        stub_licensed_features(group_level_analytics_dashboard: false)
      end

      it { expect_disallowed(:modify_value_stream_dashboard_settings) }
    end
  end

  context 'when contribution analytics is available' do
    before do
      stub_licensed_features(contribution_analytics: true)
    end

    describe 'when user is not a member of the group' do
      let_it_be(:private_group) { create(:group, :private) }

      subject { described_class.new(non_group_member, private_group) }

      context 'when user is not invited to any of the group projects' do
        it 'prevents contribution analytics abilities', :aggregate_failures do
          expect_disallowed(:read_group_contribution_analytics)
          expect_disallowed(:read_contribution_analytics)
        end
      end

      context 'when user is invited to a group project, but not to the group' do
        let_it_be(:private_project) { create(:project, :private, group: private_group, guests: non_group_member) }

        it 'prevents contribution analytics abilities', :aggregate_failures do
          expect_disallowed(:read_group_contribution_analytics)
          expect_disallowed(:read_contribution_analytics)
        end
      end
    end
  end

  context 'when contribution analytics is not available' do
    let(:current_user) { developer }

    before do
      stub_licensed_features(contribution_analytics: false)
    end

    it 'prevents contribution analytics abilities', :aggregate_failures do
      expect_disallowed(:read_group_contribution_analytics)
      expect_disallowed(:read_contribution_analytics)
    end
  end

  context 'when dora4 analytics is not available' do
    let(:current_user) { developer }

    before do
      stub_licensed_features(dora4_analytics: false)
    end

    it { expect_disallowed(:read_dora4_analytics) }
  end

  describe 'cd abilities' do
    # CD entities are organization-only. Group ownership is deferred to a later iteration.
    it 'does not define them' do
      expect(described_class.ability_map.map.keys).not_to include(
        :read_cd_application, :create_cd_application, :read_cd_environment, :create_cd_environment
      )
    end
  end

  describe ':read_enterprise_ai_analytics' do
    context 'when on SAAS', :saas do
      it_behaves_like 'ai permission to', :read_enterprise_ai_analytics
    end

    context 'when on self-managed' do
      it_behaves_like 'ai permission to', :read_enterprise_ai_analytics
    end
  end

  describe ':read_pro_ai_analytics' do
    context 'when on SAAS', :saas do
      it_behaves_like 'ai permission to', :read_pro_ai_analytics
    end

    context 'when on self-managed' do
      it_behaves_like 'ai permission to', :read_pro_ai_analytics
    end
  end

  describe 'analytics value streams' do
    let(:value_stream_permissions) do
      %i[create_value_stream update_value_stream delete_value_stream]
    end

    context 'when feature is available' do
      let(:current_user) { reporter }

      before do
        stub_licensed_features(cycle_analytics_for_groups: true)
      end

      it { expect_allowed(*value_stream_permissions) }
    end

    context 'when feature is not available' do
      context 'and user is admin', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_disallowed(*value_stream_permissions) }
      end

      context 'and user is reporter' do
        let(:current_user) { reporter }

        it { expect_disallowed(*value_stream_permissions) }
      end
    end
  end

  context 'when exporting group memberships' do
    let(:current_user) { owner }

    context 'when exporting user permissions is not available' do
      before do
        stub_licensed_features(export_user_permissions: false)
      end

      it { expect_disallowed(:export_group_memberships) }
    end
  end

  context 'when group activity analytics is not available' do
    let(:current_user) { developer }

    before do
      stub_licensed_features(group_activity_analytics: false)
    end

    it { expect_disallowed(:read_group_activity_analytics) }
  end

  context 'when group CI/CD analytics' do
    let(:current_user) { reporter }

    context 'when only pipelines feature is available' do
      before do
        stub_licensed_features(group_ci_cd_analytics_pipelines: true, group_ci_cd_analytics_releases: false)
      end

      it { expect_allowed(:view_group_ci_cd_analytics) }
    end

    context 'when only releases feature is available' do
      before do
        stub_licensed_features(group_ci_cd_analytics_pipelines: false, group_ci_cd_analytics_releases: true)
      end

      it { expect_allowed(:view_group_ci_cd_analytics) }
    end

    context 'when no group CI/CD analytics features are available' do
      before do
        stub_licensed_features(group_ci_cd_analytics_pipelines: false, group_ci_cd_analytics_releases: false)
      end

      it { expect_disallowed(:view_group_ci_cd_analytics) }
    end
  end

  context 'when group repository analytics is not available' do
    let(:current_user) { maintainer }

    before do
      stub_licensed_features(group_repository_analytics: false)
    end

    it { expect_disallowed(:read_group_repository_analytics) }
  end

  context 'when group cycle analytics is not available' do
    let(:current_user) { maintainer }

    before do
      stub_licensed_features(cycle_analytics_for_groups: false)
    end

    it { expect_disallowed(:read_cycle_analytics) }
  end

  context 'when group coverage reports is not available' do
    let(:current_user) { maintainer }

    before do
      stub_licensed_features(group_coverage_reports: false)
    end

    it { expect_disallowed(:read_group_coverage_reports) }
  end

  describe 'per group SAML' do
    let(:saml_sso_permissions) do
      %i[read_saml_sso_setting update_saml_sso_setting reset_scim_token]
    end

    context 'when group_saml is configured and licensed' do
      let(:current_user) { owner }

      before do
        stub_group_saml_config(true)
        stub_licensed_features(group_saml: true)
      end

      it { expect_allowed(*saml_sso_permissions) }

      context 'when user is maintainer' do
        let(:current_user) { maintainer }

        it { expect_disallowed(*saml_sso_permissions) }
      end
    end

    context 'when group_saml is unavailable' do
      let(:current_user) { owner }

      context 'when group saml config is disabled' do
        before do
          stub_group_saml_config(false)
        end

        it { expect_disallowed(*saml_sso_permissions) }
      end

      context 'when the group is a subgroup' do
        before do
          stub_group_saml_config(true)
        end

        subject { described_class.new(current_user, subgroup) }

        it { expect_disallowed(*saml_sso_permissions) }
      end

      context 'when the feature is not licensed' do
        before do
          stub_group_saml_config(true)
          stub_licensed_features(group_saml: false)
        end

        it { expect_disallowed(*saml_sso_permissions) }
      end
    end

    context 'when group_saml is available' do
      before do
        stub_licensed_features(group_saml: true)
      end

      context 'when group_saml_group_sync is not licensed' do
        context 'with an enabled SAML provider' do
          let_it_be(:saml_provider) { create(:saml_provider, group: group, enabled: true) }

          context 'when user is owner' do
            let(:current_user) { owner }

            it { expect_disallowed(:admin_saml_group_links) }
          end

          context 'when user is admin' do
            let(:current_user) { admin }

            it 'is disallowed even with admin mode', :enable_admin_mode do
              expect_disallowed(:admin_saml_group_links)
            end
          end
        end
      end

      context 'when group_saml_group_sync is licensed', :saas do
        before do
          stub_group_saml_config(true)
          stub_application_setting(check_namespace_plan: true)
        end

        before_all do
          create(:license, plan: License::ULTIMATE_PLAN)
          create(:gitlab_subscription, :premium, namespace: group)
        end

        context 'without an enabled SAML provider' do
          context 'when user is maintainer' do
            let(:current_user) { maintainer }

            it { expect_disallowed(:admin_saml_group_links) }
          end

          context 'when user is owner' do
            let(:current_user) { owner }

            it { expect_disallowed(:admin_saml_group_links) }
          end

          context 'when user is admin' do
            let(:current_user) { admin }

            context 'when admin mode is enabled', :enable_admin_mode do
              it { expect_disallowed(:admin_saml_group_links) }
            end

            context 'when admin mode is disabled' do
              it { expect_disallowed(*saml_sso_permissions) }
              it { expect_disallowed(:admin_saml_group_links) }
            end
          end
        end

        context 'with an enabled SAML provider' do
          let_it_be(:saml_provider) { create(:saml_provider, group: group, enabled: true) }

          context 'when user is maintainer' do
            let(:current_user) { maintainer }

            it { expect_disallowed(:admin_saml_group_links) }
          end

          context 'when user is owner' do
            let(:current_user) { owner }

            it { expect_allowed(:admin_saml_group_links) }
          end

          context 'when user is admin' do
            let(:current_user) { admin }

            context 'when admin mode is enabled', :enable_admin_mode do
              it { expect_allowed(:admin_saml_group_links) }
            end

            context 'when admin mode is disabled' do
              it { expect_disallowed(:admin_saml_group_links) }
            end
          end

          context 'when the group is a subgroup' do
            let(:current_user) { owner }

            subject { described_class.new(current_user, subgroup) }

            it { expect_allowed(:admin_saml_group_links) }
          end
        end
      end

      context 'with SSO enforcement enabled' do
        let(:current_user) { guest }

        let_it_be(:saml_provider) { create(:saml_provider, group: group, enforced_sso: true) }

        context 'when in context of the user web activity' do
          around do |example|
            session = {}

            session['warden.user.user.key'] = [[current_user.id], current_user.authenticatable_salt]

            Gitlab::Session.with_session(session) do
              example.run
            end
          end

          it 'prevents access without a SAML session' do
            expect_disallowed(:read_group)
          end

          it 'allows access with a SAML session' do
            Gitlab::Auth::GroupSaml::SsoEnforcer.new(saml_provider).update_session

            expect_allowed(:read_group)
          end
        end

        context 'when there is no global session or sso state' do
          it "allows access because we haven't yet restricted all use cases" do
            expect_allowed(:read_group)
          end

          context 'when the current user is a deploy token' do
            let(:current_user) { create(:deploy_token, :group, groups: [group], read_package_registry: true) }

            it 'allows access without a SAML session' do
              expect_allowed(:read_group)
            end
          end
        end
      end

      context 'without SSO enforcement enabled' do
        let(:current_user) { guest }

        let_it_be(:saml_provider) { create(:saml_provider, group: group, enforced_sso: false) }

        context 'when in context of the user web activity' do
          around do |example|
            session = {}

            session['warden.user.user.key'] = [[current_user.id], current_user.authenticatable_salt]

            Gitlab::Session.with_session(session) do
              example.run
            end
          end

          it 'allows access when the user has no Group SAML identity' do
            expect_allowed(:read_group)
          end
        end

        context 'when there is no global session or sso state' do
          context 'when the current user is a deploy token' do
            let(:current_user) { create(:deploy_token, :group, groups: [group], read_package_registry: true) }

            it 'allows access without a SAML session' do
              expect_allowed(:read_group)
            end
          end
        end
      end
    end

    context 'when reading a group' do
      context 'when SAML SSO is enabled for resource' do
        let_it_be_with_reload(:saml_provider) { create(:saml_provider, enabled: true, enforced_sso: false) }
        let_it_be_with_refind(:root_group) { saml_provider.group }
        let_it_be_with_refind(:subgroup) { create(:group, :private, parent: root_group) }
        let_it_be_with_reload(:member_with_identity) { create(:user) }
        let_it_be_with_reload(:member_without_identity) { create(:user) }
        let_it_be_with_reload(:non_member) { create(:user) }
        let(:not_signed_in_user) { nil }

        before_all do
          create(:group_saml_identity, saml_provider: saml_provider, user: member_with_identity)
          root_group.add_developer(member_with_identity)
          root_group.add_developer(member_without_identity)
        end

        before do
          stub_licensed_features(group_saml: true, auditor_user: true)
        end

        subject { described_class.new(current_user, resource) }

        shared_examples 'does not allow read group' do
          it 'does not allow read group' do
            expect_disallowed(:read_group)
          end
        end

        shared_examples 'allows to read group' do
          it 'allows read group' do
            expect_allowed(:read_group)
          end
        end

        shared_examples 'does not allow to read group due to its visibility level' do
          it 'does not allow to read group due to its visibility level', :aggregate_failures do
            expect(resource.root_ancestor.saml_provider.enforced_sso?).to be(false)

            expect_disallowed(:read_group)
          end
        end

        # See https://docs.gitlab.com/ee/user/group/saml_sso/#sso-enforcement
        where(:resource, :resource_visibility_level, :enforced_sso?, :user, :user_is_resource_owner?,
          :user_with_saml_session?, :user_is_admin?, :enable_admin_mode?, :user_is_auditor?, :shared_examples) do
          # Project/Group visibility: Private; Enforce SSO setting: Off

          ref(:root_group) | 'private' | false | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | false | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'private' | false | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'private' | false | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | false | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'private' | false | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'private' | false | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | false | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | false | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | false | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | false | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | false | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'

          ref(:root_group) | 'private' | false | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | false | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'allows to read group'

          ref(:root_group) | 'private' | false | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'does not allow to read group due to its visibility level'
          ref(:root_group) | 'private' | false | ref(:non_member)              | nil   | nil   | true | false | nil  | 'does not allow to read group due to its visibility level'
          ref(:root_group) | 'private' | false | ref(:non_member)              | nil   | nil   | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'private' | false | ref(:non_member)              | nil   | nil   | nil  | nil   | true | 'allows to read group'
          ref(:root_group) | 'private' | false | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'does not allow to read group due to its visibility level'
          ref(:subgroup)   | 'private' | false | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'does not allow to read group due to its visibility level'
          ref(:subgroup)   | 'private' | false | ref(:non_member)              | nil   | nil   | true | false | nil  | 'does not allow to read group due to its visibility level'
          ref(:subgroup)   | 'private' | false | ref(:non_member)              | nil   | nil   | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | false | ref(:non_member)              | nil   | nil   | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'private' | false | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'does not allow to read group due to its visibility level'

          # Project/Group visibility: Private; Enforce SSO setting: On

          ref(:root_group) | 'private' | true  | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | true  | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | true  | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'

          ref(:root_group) | 'private' | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | true  | ref(:member_without_identity) | true  | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:member_without_identity) | false | nil   | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | true  | ref(:member_without_identity) | false | nil   | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_without_identity) | true  | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_without_identity) | false | nil   | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_without_identity) | false | nil   | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | true | 'allows to read group'

          ref(:root_group) | 'private' | true  | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | true  | ref(:non_member)              | nil   | nil   | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'private' | true  | ref(:non_member)              | nil   | nil   | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:non_member)              | nil   | nil   | nil  | nil   | true | 'allows to read group'
          ref(:root_group) | 'private' | true  | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:non_member)              | nil   | nil   | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'private' | true  | ref(:non_member)              | nil   | nil   | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:non_member)              | nil   | nil   | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'private' | true  | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'does not allow read group'

          # Project/Group visibility: Public; Enforce SSO setting: Off

          ref(:root_group) | 'public'  | false | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'public'  | false | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | false | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | false | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'public'  | false | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | false | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'

          ref(:root_group) | 'public'  | false | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | false | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'allows to read group'

          ref(:root_group) | 'public'  | false | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | false | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | false | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | false | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'allows to read group'

          # Project/Group visibility: Public; Enforce SSO setting: On

          ref(:root_group) | 'public'  | true  | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'public'  | true  | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | true  | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | true  | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'public'  | true  | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | true  | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_with_identity)    | false | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_with_identity)    | true  | false | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_with_identity)    | false | true  | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_with_identity)    | false | false | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_with_identity)    | false | false | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_with_identity)    | false | false | nil  | nil   | true | 'allows to read group'

          ref(:root_group) | 'public'  | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:root_group) | 'public'  | true  | ref(:member_without_identity) | true  | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | true  | ref(:member_without_identity) | false | nil   | true | false | nil  | 'does not allow read group'
          ref(:root_group) | 'public'  | true  | ref(:member_without_identity) | false | nil   | true | true  | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | true | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_without_identity) | true  | nil   | nil  | nil   | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_without_identity) | false | nil   | true | false | nil  | 'does not allow read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_without_identity) | false | nil   | true | true  | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:member_without_identity) | false | nil   | nil  | nil   | true | 'allows to read group'

          ref(:root_group) | 'public'  | true  | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:root_group) | 'public'  | true  | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:non_member)              | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
          ref(:subgroup)   | 'public'  | true  | ref(:not_signed_in_user)      | nil   | nil   | nil  | nil   | nil  | 'allows to read group'
        end

        with_them do
          context "when SSO-only enforcement option is #{params[:enforced_sso?] ? 'enabled' : 'not enabled'}" do
            around do |example|
              session = {}

              session['warden.user.user.key'] = [[user.id], user.authenticatable_salt] if user.is_a?(User)

              Gitlab::Session.with_session(session) do
                example.run
              end
            end

            before do
              saml_provider.update!(enforced_sso: enforced_sso?)
            end

            context "when resource is #{params[:resource_visibility_level]}" do
              before do
                resource.update!(visibility_level: Gitlab::VisibilityLevel.string_options[resource_visibility_level])
              end

              context 'for user', enable_admin_mode: params[:enable_admin_mode?] do
                before do
                  if user_is_resource_owner?
                    resource.root_ancestor.member(user).update_column(:access_level, Gitlab::Access::OWNER)
                  end

                  Gitlab::Auth::GroupSaml::SsoEnforcer.new(saml_provider).update_session if user_with_saml_session?

                  user.update!(admin: true) if user_is_admin?
                  user.update!(auditor: true) if user_is_auditor?
                end

                let(:current_user) { user }

                include_examples params[:shared_examples]
              end
            end
          end
        end
      end
    end
  end

  describe 'admin_saml_group_links for global SAML' do
    let(:current_user) { owner }

    it { expect_disallowed(:admin_saml_group_links) }

    context 'when global SAML is enabled' do
      context 'when the groups attribute is not configured' do
        before do
          stub_basic_saml_config
        end

        it { expect_disallowed(:admin_saml_group_links) }
      end

      context 'when the groups attribute is configured' do
        before do
          stub_omniauth_config(providers: [{ name: 'saml', groups_attribute: 'Groups', args: {} }])
        end

        it { expect_disallowed(:admin_saml_group_links) }

        context 'when saml_group_sync feature is licensed' do
          before do
            stub_licensed_features(saml_group_sync: true)
          end

          it { expect_allowed(:admin_saml_group_links) }

          context 'when the current user is not an admin or owner' do
            let(:current_user) { maintainer }

            it { expect_disallowed(:admin_saml_group_links) }
          end
        end
      end
    end
  end

  context 'with ip restriction' do
    let(:current_user) { maintainer }

    before do
      allow(Gitlab::IpAddressState).to receive(:current).and_return('192.168.0.2')
      stub_licensed_features(group_ip_restriction: true, epics: true)
      stub_config(dependency_proxy: { enabled: true })
    end

    context 'when address is within the range' do
      before_all do
        create(:ip_restriction, group: group, range: '192.168.0.0/24')
      end

      it 'allows access', :aggregate_failures do
        expect_allowed(
          :create_epic,
          :create_package,
          :delete_package,
          :read_dependency_proxy,
          :read_group,
          :read_milestone,
          :read_package
        )
        expect_disallowed(:admin_package, :admin_dependency_proxy)
      end
    end

    context 'when address is outside the range' do
      before_all do
        create(:ip_restriction, group: group, range: '10.0.0.0/8')
      end

      context 'as maintainer' do
        it 'prevents access' do
          expect_disallowed(
            :admin_dependency_proxy,
            :admin_package,
            :create_epic,
            :create_package,
            :delete_package,
            :read_dependency_proxy,
            :read_group,
            :read_milestone,
            :read_package
          )
        end
      end

      context 'as owner' do
        let(:current_user) { owner }

        it 'allows access' do
          expect_allowed(
            :admin_dependency_proxy,
            :admin_package,
            :create_package,
            :delete_package,
            :read_dependency_proxy,
            :read_group,
            :read_milestone,
            :read_package
          )
        end
      end

      context 'as auditor' do
        let(:current_user) { auditor }

        it 'allows read access', :aggregate_failures do
          expect_allowed(:read_group, :read_milestone, :read_audit_event, :read_dependency_proxy)
          expect_disallowed(:admin_dependency_proxy)
        end
      end
    end
  end

  context 'when LDAP sync is not enabled' do
    context 'when user is owner' do
      let(:current_user) { owner }

      it { expect_disallowed(:override_group_member) }
      it { expect_allowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }

      context 'when group owners cannot manage ldap' do
        before do
          stub_application_setting(allow_group_owners_to_manage_ldap: false)
        end

        it { expect_disallowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }
      end
    end

    context 'when user is admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_disallowed(:override_group_member) }
      end

      context 'when admin mode is disabled' do
        it { expect_disallowed(:override_group_member) }
        it { expect_disallowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }
      end
    end
  end

  context 'when memberships locked to SAML' do
    let(:saml_with_group_sync) do
      {
        name: 'saml',
        groups_attribute: 'groups',
        external_groups: [],
        args: {}
      }
    end

    before do
      stub_application_setting(lock_memberships_to_saml: true)
      stub_licensed_features(saml_group_sync: true)
    end

    context 'when group is a root group' do
      before do
        stub_omniauth_config(providers: [saml_with_group_sync])
        allow(Devise).to receive(:omniauth_providers).and_return([:saml])
      end

      context 'when SAML group link sync is enabled' do
        before_all do
          create(:saml_group_link, group: group)
        end

        context 'when user is admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:admin_group_member) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:admin_group_member) }
          end
        end

        context 'when user is owner' do
          let(:current_user) { owner }

          it 'blocks member management' do
            expect_disallowed(
              :admin_group_member, :invite_group_members, :create_group_member,
              :update_group_member, :read_group_member_invite, :read_member_approval
            )
          end
        end
      end

      # The lock applies even without SAML group links; their absence must not unlock member management.
      context 'when the group has no SAML group links' do
        context 'when user is admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:admin_group_member) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:admin_group_member) }
          end
        end

        context 'when user is owner' do
          let(:current_user) { owner }

          it 'blocks member management' do
            expect_disallowed(
              :admin_group_member, :invite_group_members, :create_group_member,
              :update_group_member, :read_group_member_invite, :read_member_approval
            )
          end
        end
      end
    end

    context 'when group is not a root group' do
      let_it_be(:parent_group) { create(:group, owners: owner) }
      let_it_be(:group) { create(:group, :private, parent: parent_group, owners: owner) }

      before do
        stub_omniauth_config(providers: [saml_with_group_sync])
        allow(Devise).to receive(:omniauth_providers).and_return([:saml])
      end

      context 'when SAML group link sync is enabled' do
        before_all do
          create(:saml_group_link, group: parent_group)
        end

        context 'when user is admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:admin_group_member) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:admin_group_member) }
          end
        end

        context 'when user is owner' do
          let(:current_user) { owner }

          it 'blocks member management' do
            expect_disallowed(
              :admin_group_member, :invite_group_members, :create_group_member,
              :update_group_member, :read_group_member_invite, :read_member_approval
            )
          end
        end

        context 'when child group has different owner than parent group' do
          let_it_be(:sub_group_owner) { create(:user, owner_of: group) }
          let(:current_user) { sub_group_owner }

          it { expect_disallowed(:admin_group_member) }
        end
      end

      context 'when the group has no SAML group links' do
        context 'when user is admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:admin_group_member) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:admin_group_member) }
          end
        end

        context 'when user is owner' do
          let(:current_user) { owner }

          it 'blocks member management' do
            expect_disallowed(
              :admin_group_member, :invite_group_members, :create_group_member,
              :update_group_member, :read_group_member_invite, :read_member_approval
            )
          end
        end
      end
    end

    context 'when group is synced via GroupSaml', :saas do
      before do
        stub_licensed_features(group_saml: true, saml_group_sync: true)
        stub_group_saml_config(true)
        create(:saml_provider, group: group.root_ancestor, enabled: true)
      end

      context 'when SAML group link is configured' do
        before_all do
          create(:saml_group_link, group: group)
        end

        context 'when user is admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:admin_group_member) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:admin_group_member) }
          end
        end

        context 'when user is owner' do
          let(:current_user) { owner }

          it 'blocks member management' do
            expect_disallowed(
              :admin_group_member, :invite_group_members, :create_group_member,
              :update_group_member, :read_group_member_invite, :read_member_approval
            )
          end
        end
      end

      context 'when the group has no SAML group links' do
        context 'when user is admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:admin_group_member) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:admin_group_member) }
          end
        end

        context 'when user is owner' do
          let(:current_user) { owner }

          it 'blocks member management' do
            expect_disallowed(
              :admin_group_member, :invite_group_members, :create_group_member,
              :update_group_member, :read_group_member_invite, :read_member_approval
            )
          end
        end
      end
    end
  end

  context 'when LDAP sync is enabled' do
    before do
      allow(group).to receive(:ldap_synced?).and_return(true)
    end

    context 'when user is maintainer' do
      let(:current_user) { maintainer }

      it { expect_disallowed(:override_group_member) }
      it { expect_disallowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }
    end

    context 'when user is owner' do
      let(:current_user) { owner }

      context 'when group owners can manage ldap' do
        it { expect_allowed(:override_group_member) }
      end

      it 'blocks member management' do
        expect_disallowed(:admin_group_member, :create_group_member, :read_group_member_invite, :read_member_approval)
      end

      context 'when group owners cannot manage ldap' do
        before do
          stub_application_setting(allow_group_owners_to_manage_ldap: false)
        end

        it { expect_disallowed(:override_group_member) }
        it { expect_disallowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }
      end
    end

    context 'when user is admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_allowed(:override_group_member) }
        it { expect_allowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }
      end

      context 'when admin mode is disabled' do
        it { expect_disallowed(:override_group_member) }
        it { expect_disallowed(:create_ldap_group_link, :delete_ldap_group_link, :read_ldap_group_link) }
      end
    end

    context 'when memberships locked to LDAP' do
      before do
        stub_application_setting(allow_group_owners_to_manage_ldap: true)
        stub_application_setting(lock_memberships_to_ldap: true)
      end

      context 'when user is admin' do
        let(:current_user) { admin }

        context 'when admin mode enabled', :enable_admin_mode do
          it { expect_allowed(:override_group_member) }
          it { expect_allowed(:update_group_member) }
        end

        context 'when admin mode disabled' do
          it { expect_disallowed(:override_group_member) }
          it { expect_disallowed(:update_group_member) }
        end
      end

      context 'when user is owner' do
        let(:current_user) { owner }

        it 'blocks member management' do
          expect_disallowed(:admin_group_member, :create_group_member, :read_group_member_invite, :read_member_approval)
        end

        it { expect_disallowed(:override_group_member) }
        it { expect_disallowed(:update_group_member) }
        it { expect_allowed(:admin_service_account_member) }
      end
    end
  end

  context 'when memberships locked to LDAP and the group is not synced' do
    before do
      stub_application_setting(lock_memberships_to_ldap: true)
    end

    context 'when user is owner' do
      let(:current_user) { owner }

      it { expect_disallowed(:read_group_member_invite, :read_member_approval) }

      context 'when memberships are not locked' do
        before do
          stub_application_setting(lock_memberships_to_ldap: false)
        end

        it { expect_allowed(:read_group_member_invite, :read_member_approval) }
      end
    end

    context 'when user is admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_allowed(:read_group_member_invite, :read_member_approval) }
      end
    end
  end

  describe 'member invites and approvals of an archived group or a group pending deletion' do
    let(:current_user) { owner }

    it { expect_allowed(:read_group_member_invite, :read_member_approval) }

    context 'when the group is archived' do
      before do
        group.namespace_settings.update!(archived: true)
      end

      it { expect_disallowed(:read_group_member_invite, :read_member_approval) }

      context 'when user is admin', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_disallowed(:read_group_member_invite, :read_member_approval) }
      end
    end

    context 'when the group is scheduled for deletion' do
      let_it_be(:scheduled_group) { create(:group, :private, :deletion_scheduled, owners: owner) }

      subject { described_class.new(current_user, scheduled_group) }

      it { expect_disallowed(:read_group_member_invite, :read_member_approval) }
    end
  end

  describe 'read_group_credentials_inventory' do
    let(:current_user) { owner }

    context 'when SaaS and the license are on', :saas do
      before do
        stub_licensed_features(credentials_inventory: true)
      end

      it { expect_allowed(:read_group_credentials_inventory) }
    end

    context 'when SaaS is off' do
      before do
        stub_licensed_features(credentials_inventory: true)
      end

      it { expect_disallowed(:read_group_credentials_inventory) }
    end

    context 'when the license is off', :saas do
      before do
        stub_licensed_features(credentials_inventory: false)
      end

      it { expect_disallowed(:read_group_credentials_inventory) }
    end

    context 'when in subgroup', :saas do
      let_it_be(:subgroup) { create(:group, :private, parent: group) }

      subject { described_class.new(current_user, subgroup) }

      before do
        stub_licensed_features(credentials_inventory: true)
      end

      it { expect_disallowed(:read_group_credentials_inventory) }
    end
  end

  describe 'revoke_personal_access_token' do
    let(:current_user) { owner }

    context 'when SaaS and the license are on', :saas do
      before do
        stub_licensed_features(credentials_inventory: true)
      end

      it { expect_allowed(:revoke_personal_access_token) }
    end

    context 'when SaaS is off' do
      before do
        stub_licensed_features(credentials_inventory: true)
      end

      it { expect_disallowed(:revoke_personal_access_token) }
    end

    context 'when the license is off', :saas do
      before do
        stub_licensed_features(credentials_inventory: false)
      end

      it { expect_disallowed(:revoke_personal_access_token) }
    end

    context 'when in subgroup', :saas do
      let_it_be(:subgroup) { create(:group, :private, parent: group) }

      subject { described_class.new(current_user, subgroup) }

      before do
        stub_licensed_features(credentials_inventory: true)
      end

      it { expect_disallowed(:revoke_personal_access_token) }
    end
  end

  describe 'revoke_user_credential' do
    let(:current_user) { owner }
    let(:licensed_features) { { credentials_inventory: true, group_level_compliance_dashboard: true } }

    before do
      stub_licensed_features(**licensed_features)
    end

    context 'when SaaS and the licenses are on', :saas do
      it { expect_allowed(:revoke_user_credential) }

      context 'when the user is an admin' do
        let(:current_user) { admin }

        context 'with admin mode enabled', :enable_admin_mode do
          it { expect_allowed(:revoke_user_credential) }
        end

        context 'with admin mode disabled' do
          it { expect_disallowed(:revoke_user_credential) }
        end
      end

      context 'when in a subgroup' do
        subject { described_class.new(current_user, subgroup) }

        it { expect_disallowed(:revoke_user_credential) }
      end

      context 'when the compliance dashboard license is off' do
        let(:licensed_features) { { credentials_inventory: true, group_level_compliance_dashboard: false } }

        it { expect_disallowed(:revoke_user_credential) }
      end

      context 'when the credentials inventory license is off' do
        let(:licensed_features) { { credentials_inventory: false, group_level_compliance_dashboard: true } }

        it { expect_disallowed(:revoke_user_credential) }
      end
    end

    context 'when self-managed' do
      let(:licensed_features) { { group_level_compliance_dashboard: true } }

      it { expect_allowed(:revoke_user_credential) }

      context 'when in a subgroup' do
        subject { described_class.new(current_user, subgroup) }

        it { expect_disallowed(:revoke_user_credential) }
      end

      context 'when the compliance dashboard license is off' do
        let(:licensed_features) { { group_level_compliance_dashboard: false } }

        it { expect_disallowed(:revoke_user_credential) }
      end
    end
  end

  describe 'change_prevent_group_forking' do
    let(:current_user) { owner }

    context 'when feature is disabled' do
      it { expect_disallowed(:change_prevent_group_forking) }
    end

    context 'when feature is enabled' do
      before do
        stub_licensed_features(group_forking_protection: true)
      end

      context 'when group has parent' do
        let_it_be(:group) { create(:group, :private, parent: create(:group)) }

        it { expect_disallowed(:change_prevent_group_forking) }
      end
    end
  end

  describe "granular vulnerability permissions on an archived group" do
    let_it_be(:user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group, maintainers: user) }

    let(:permissions) do
      %i[admin_vulnerability confirm_vulnerability dismiss_vulnerability resolve_vulnerability
        revert_vulnerability update_vulnerability_severity]
    end

    subject { described_class.new(user, group) }

    before do
      stub_licensed_features(security_dashboard: true)
    end

    it { expect_allowed(*permissions) }

    context "when the group is archived" do
      before do
        group.namespace_settings.update!(archived: true)
      end

      it { expect_disallowed(*permissions) }
    end
  end

  describe "security dashboard policies" do
    let(:policies) do
      %i[admin_vulnerability confirm_vulnerability dismiss_vulnerability read_group_security_dashboard
        read_vulnerability resolve_vulnerability revert_vulnerability update_vulnerability_severity]
    end

    context "with security_dashboard enabled and admin mode disabled" do
      let(:current_user) { admin }

      before do
        stub_licensed_features(security_dashboard: true)
      end

      it { expect_disallowed(*policies, :read_vulnerability_statistics) }
    end

    context "with security_dashboard disabled" do
      where(role: %i[security_manager owner admin])

      with_them do
        let(:current_user) { public_send(role) }

        before do
          stub_licensed_features(security_dashboard: false)
          enable_admin_mode!(current_user) if role == :admin
        end

        it { expect_disallowed(*policies) }
      end
    end
  end

  describe 'resolve_vulnerability_with_ai' do
    before do
      stub_licensed_features(
        security_dashboard: true,
        ai_features: true
      )
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:allowed_to_use?).and_return(true)
      end
    end

    context 'when user cannot :read_security_resource' do
      let(:current_user) { guest }

      before do
        group.namespace_settings.update!(duo_features_enabled: true)
      end

      it { expect_disallowed(:resolve_vulnerability_with_ai) }
    end

    context 'when user can?(:read_security_resource)' do
      let(:current_user) { developer }

      where(:duo_features_enabled, :allowed) do
        true  | true
        false | false
      end

      with_them do
        before do
          group.namespace_settings.update!(duo_features_enabled: duo_features_enabled)
        end

        it { allowed ? expect_allowed(:resolve_vulnerability_with_ai) : expect_disallowed(:resolve_vulnerability_with_ai) }
      end
    end
  end

  describe 'access_ai_review_mr permission' do
    let(:current_user) { developer }

    before do
      stub_licensed_features(ai_features: true)
      group.namespace_settings.update!(duo_features_enabled: true)
    end

    it 'calls allowed_to_use? with correct root_namespace parameter', :request_store do
      expect(::Ai::UserAuthorizer.for(current_user)).to receive(:allowed_to_use?).with(
        :review_merge_request,
        licensed_feature: :review_merge_request,
        root_namespace: group.root_ancestor
      ).and_return(true)

      expect_allowed(:access_ai_review_mr)
    end

    context 'when user is not allowed to use review_merge_request' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:review_merge_request, licensed_feature: :review_merge_request, root_namespace: group.root_ancestor)
            .and_return(false)
        end
      end

      it { expect_disallowed(:access_ai_review_mr) }
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      it { expect_disallowed(:access_ai_review_mr) }
    end
  end

  describe ':read_dependency' do
    context 'when licensed feature `dependency_scanning` is enabled and admin mode is disabled' do
      let(:current_user) { admin }

      before do
        stub_licensed_features(dependency_scanning: true)
      end

      it { expect_disallowed(:read_dependency) }
    end

    context 'when licensed feature `dependency_scanning` is disabled' do
      where(role: %i[security_manager owner admin])

      with_them do
        let(:current_user) { public_send(role) }

        before do
          stub_licensed_features(dependency_scanning: false)
          enable_admin_mode!(current_user) if role == :admin
        end

        it { expect_disallowed(:read_dependency) }
      end
    end
  end

  describe ':read_licenses' do
    context 'when licensed feature `license_scanning` is enabled and admin mode is disabled' do
      let(:current_user) { admin }

      before do
        stub_licensed_features(license_scanning: true)
      end

      it { expect_disallowed(:read_licenses) }
    end

    context 'when licensed feature `license_scanning` is disabled' do
      where(role: %i[security_manager owner admin])

      with_them do
        let(:current_user) { public_send(role) }

        before do
          stub_licensed_features(license_scanning: false)
          enable_admin_mode!(current_user) if role == :admin
        end

        it { expect_disallowed(:read_licenses) }
      end
    end
  end

  describe 'read_group_security_dashboard & create_vulnerability_export' do
    let(:abilities) do
      %i[read_group_security_dashboard create_vulnerability_export read_security_resource]
    end

    before do
      stub_licensed_features(security_dashboard: true)
    end

    context 'with admin when admin mode is disabled' do
      let(:current_user) { admin }

      it { expect_disallowed(*abilities) }
    end

    context 'with developer when security dashboard features is not available' do
      let(:current_user) { developer }

      before do
        stub_licensed_features(security_dashboard: false)
      end

      it { expect_disallowed(*abilities) }
    end

    context 'with non member' do
      let(:current_user) { non_group_member }

      it { expect_disallowed(*abilities) }
    end

    context 'with anonymous' do
      let(:current_user) { nil }

      it { expect_disallowed(*abilities) }
    end
  end

  context 'when push_rules is enabled by the current license' do
    before do
      stub_licensed_features(push_rules: true)
    end

    let(:current_user) { maintainer }

    it { expect_allowed(:read_push_rule, :create_push_rule, :update_push_rule, :delete_push_rule) }
  end

  context 'when push_rules is not enabled by the current license' do
    before do
      stub_licensed_features(push_rules: false)
    end

    let(:current_user) { maintainer }

    it { expect_disallowed(:read_push_rule, :create_push_rule, :update_push_rule, :delete_push_rule) }
  end

  context 'when commit_committer_check is not enabled by the current license' do
    before do
      stub_licensed_features(commit_committer_check: false)
    end

    let(:current_user) { maintainer }

    it { expect_disallowed(:change_commit_committer_check) }
  end

  context 'when commit_committer_name_check is not enabled by the current license' do
    before do
      stub_licensed_features(commit_committer_name_check: false)
    end

    let(:current_user) { maintainer }

    it { expect_disallowed(:change_commit_committer_name_check) }
  end

  context 'when reject_unsigned_commits is not enabled by the current license' do
    before do
      stub_licensed_features(reject_unsigned_commits: false)
    end

    let(:current_user) { maintainer }

    it { expect_disallowed(:change_reject_unsigned_commits) }
  end

  context 'when reject_non_dco_commits is not enabled by the current license' do
    before do
      stub_licensed_features(reject_non_dco_commits: false)
    end

    let(:current_user) { maintainer }

    it { expect_disallowed(:change_reject_non_dco_commits) }
  end

  describe '#read_group_saml_identity' do
    let_it_be_with_reload(:saml_provider) { create(:saml_provider, group: group, enabled: true) }

    context 'for owner' do
      let(:current_user) { owner }

      it { expect_allowed(:read_group_saml_identity) }

      context 'without Group SAML enabled' do
        before do
          saml_provider.update!(enabled: false)
        end

        it { expect_disallowed(:read_group_saml_identity) }
      end
    end

    %w[maintainer developer reporter guest].each do |role|
      context "for #{role}" do
        let(:current_user) { public_send(role) }

        it { expect_disallowed(:read_group_saml_identity) }
      end
    end
  end

  describe '#read_group_scim_identity' do
    let_it_be_with_reload(:saml_provider) { create(:saml_provider, group: group, enabled: true) }

    context 'for owner' do
      let(:current_user) { owner }

      it { expect_allowed(:read_group_scim_identity) }

      context 'without Group SAML enabled' do
        before do
          saml_provider.update!(enabled: false)
        end

        it { expect_disallowed(:read_group_scim_identity) }
      end
    end

    %w[maintainer developer reporter guest].each do |role|
      context "for #{role}" do
        let(:current_user) { public_send(role) }

        it { expect_disallowed(:read_group_scim_identity) }
      end
    end
  end

  describe 'update_default_branch_protection' do
    context 'for an admin' do
      let(:current_user) { admin }

      context 'when the `default_branch_protection_restriction_in_groups` feature is available' do
        before do
          stub_licensed_features(default_branch_protection_restriction_in_groups: true)
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is enabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: true)
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:update_default_branch_protection) }
          end
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:update_default_branch_protection) }
          end
        end
      end

      context 'when the `default_branch_protection_restriction_in_groups` feature is not available' do
        before do
          stub_licensed_features(default_branch_protection_restriction_in_groups: false)
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is enabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: true)
          end

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:update_default_branch_protection) }
          end
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:update_default_branch_protection) }
          end
        end
      end
    end

    context 'for an owner' do
      let(:current_user) { owner }

      context 'when the `default_branch_protection_restriction_in_groups` feature is available' do
        before do
          stub_licensed_features(default_branch_protection_restriction_in_groups: true)
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          it { expect_disallowed(:update_default_branch_protection) }
        end
      end

      context 'when the `default_branch_protection_restriction_in_groups` feature is not available' do
        before do
          stub_licensed_features(default_branch_protection_restriction_in_groups: false)
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is enabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: true)
          end

          it { expect_allowed(:update_default_branch_protection) }
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          it { expect_allowed(:update_default_branch_protection) }
        end
      end
    end
  end

  context 'when user is admin and admin mode is disabled' do
    let(:current_user) { admin }

    it 'disallows admin and role abilities' do
      expect_disallowed(
        :lock_namespace_duo_feature,
        :read_any_audit_event,
        :read_audit_event,
        :read_compute_minutes,
        :read_subscription_usage,
        :read_usage_quotas,
        :update_subscription_usage_cap,
        :view_productivity_analytics
      )
    end
  end

  context 'when group is read only' do
    let(:current_user) { owner }
    let(:policies) do
      %i[create_epic update_epic admin_pipeline register_group_runners add_cluster create_cluster
        update_cluster admin_cluster create_deploy_token create_subgroup create_package]
    end

    before do
      allow(group).to receive(:read_only?).and_return(true)
      stub_licensed_features(epics: true)
    end

    it { expect_disallowed(*policies) }
    it { expect_allowed(:read_billable_member) }
    it { expect_allowed(:update_runner) }
  end

  context 'when under .com', :saas do
    it_behaves_like 'model with wiki policies' do
      let_it_be_with_refind(:container) { create(:group_with_plan, plan: :premium_plan) }
      let_it_be(:user) { owner }

      before_all do
        create(:license, plan: License::PREMIUM_PLAN)
      end

      before do
        enable_namespace_license_check!
      end

      def set_access_level(access_level)
        container.group_feature.update_attribute(:wiki_access_level, access_level)
      end

      context 'when the feature is not licensed on this group' do
        let_it_be(:container) { create(:group_with_plan, plan: :bronze_plan) }

        it 'does not include the wiki permissions' do
          expect_disallowed(*wiki_permissions[:all])
        end
      end
    end
  end

  it_behaves_like 'update namespace limit policy'

  context 'with group access tokens', :saas do
    context 'with GitLab.com Core resource access tokens', :saas do
      before do
        stub_ee_application_setting(should_check_namespace_plan: true)
      end

      context 'with owner access' do
        let(:current_user) { owner }

        it { expect_disallowed(:create_resource_access_token) }
        it { expect_disallowed(:update_resource_access_token_setting) }
        it { expect_allowed(:read_resource_access_token) }
        it { expect_allowed(:delete_resource_access_token) }
      end
    end

    context 'on GitLab.com paid', :saas do
      let_it_be_with_refind(:group) { create(:group_with_plan, plan: :bronze_plan) }

      context 'with owner' do
        let(:current_user) { owner }

        before_all do
          group.add_owner(owner)
        end

        it_behaves_like 'GitLab.com Paid plan resource access tokens'

        context 'when creating resource access tokens' do
          context 'when resource access token creation is not allowed' do
            before do
              group.namespace_settings.update_column(:resource_access_token_creation_allowed, false)
            end

            it { expect_disallowed(:create_resource_access_token) }
          end

          context 'when parent group has resource access token creation disabled' do
            let_it_be_with_reload(:namespace_settings) do
              create(:namespace_settings, resource_access_token_creation_allowed: false)
            end

            let_it_be(:parent) { create(:group_with_plan, plan: :bronze_plan, namespace_settings: namespace_settings) }
            let_it_be(:group) { create(:group, parent: parent, owners: owner) }

            context 'when user cannot create resource access tokens' do
              it { expect_disallowed(:create_resource_access_token) }
            end

            context 'when user can render admin settings for resource access token' do
              it { expect_allowed(:update_resource_access_token_setting) }
            end
          end
        end
      end
    end
  end

  describe ':read_group_release_stats' do
    context 'when `group_ci_cd_analytics_releases` feature is available' do
      before do
        stub_licensed_features(group_ci_cd_analytics_releases: true)
      end

      context 'when user is logged out' do
        let(:current_user) { nil }

        it { expect_disallowed(:read_group_release_stats) }
      end

      context 'when user is not a member of the group' do
        let(:current_user) { non_group_member }

        it { expect_disallowed(:read_group_release_stats) }
      end
    end

    context 'when `group_ci_cd_analytics_releases` feature is not available' do
      let(:current_user) { guest }

      before do
        stub_licensed_features(group_ci_cd_analytics_releases: false)
      end

      it { expect_disallowed(:read_group_release_stats) }
    end

    context 'when group is public' do
      let_it_be(:group) { create(:group, :public, guests: guest) }
      let(:current_user) { guest }

      context 'when `group_ci_cd_analytics_releases` feature is available' do
        before do
          stub_licensed_features(group_ci_cd_analytics_releases: true)
        end

        it { expect_allowed(:read_group_release_stats) }
      end

      context 'when `group_ci_cd_analytics_releases` feature is not available' do
        before do
          stub_licensed_features(group_ci_cd_analytics_releases: false)
        end

        it { expect_disallowed(:read_group_release_stats) }
      end
    end

    %i[
      read_merge_request_approval_setting
      update_merge_request_approval_setting
    ].each do |permission|
      describe ":#{permission}" do
        let(:policy) { permission }

        where(:role, :licensed, :admin_mode, :root_group, :allowed) do
          :owner      | true  | nil   | false | false
          :owner      | false | nil   | true  | false
          :admin      | true  | true  | false | false
          :admin      | false | true  | true  | false
          :admin      | true  | false | true  | false
        end

        with_them do
          let(:current_user) { public_send(role) }

          before do
            stub_licensed_features(merge_request_approvers: licensed)
            enable_admin_mode!(current_user) if admin_mode
            group.parent = build(:group) unless root_group
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end
    end

    describe 'approval rule editing' do
      context 'when the instance-level approval rule lock is enabled' do
        before do
          stub_licensed_features(admin_merge_request_approvers_rules: true, merge_request_approvers: true)
          stub_application_setting(disable_overriding_approvers_per_merge_request: true)
        end

        context 'when user is an owner' do
          let(:current_user) { owner }

          it { expect_disallowed(:create_approval_rule, :update_approval_rule, :delete_approval_rule) }
        end

        context 'when user is an admin', :enable_admin_mode do
          let(:current_user) { admin }

          it { expect_allowed(:create_approval_rule, :update_approval_rule, :delete_approval_rule) }
        end
      end
    end

    describe 'custom roles' do
      let(:license) { :custom_roles }

      context 'when on self-managed' do
        let(:current_user) { owner }

        before do
          stub_licensed_features(license => true)
        end

        it { expect_disallowed(:admin_member_role) }
      end

      describe ':admin_member_role', :saas do
        using RSpec::Parameterized::TableSyntax

        where(role: %i[owner admin])

        with_them do
          let(:current_user) { public_send(role) }

          before do
            enable_admin_mode!(current_user) if role == :admin
          end

          context 'with custom roles license' do
            let(:permissions) { [:admin_member_role, :view_member_roles] }

            context 'when memberships are locked to LDAP' do
              before do
                stub_licensed_features(license => true)
                allow(group).to receive(:ldap_synced?).and_return(true)
                stub_application_setting(allow_group_owners_to_manage_ldap: true)
                stub_application_setting(lock_memberships_to_ldap: true)
              end

              it { expect_allowed(*permissions) }
            end

            context 'when licensed feature is disabled' do
              before do
                stub_licensed_features(license => false)
              end

              it { expect_disallowed(*permissions) }
            end
          end

          context 'with default roles assignees license' do
            let(:license) { :default_roles_assignees }
            let(:permissions) { [:view_member_roles] }

            context 'when licensed feature is enabled' do
              before do
                stub_licensed_features(license => true)
              end

              it { expect_allowed(*permissions) }
            end

            context 'when licensed feature is disabled' do
              before do
                stub_licensed_features(license => false)
              end

              it { expect_disallowed(*permissions) }
            end
          end
        end
      end

      describe ':read_member_role' do
        using RSpec::Parameterized::TableSyntax

        let(:permissions) { [:read_member_role] }

        where(role: %i[guest owner admin])

        with_them do
          let(:current_user) { public_send(role) }

          before do
            enable_admin_mode!(current_user) if role == :admin
          end

          context 'when memberships are locked to LDAP' do
            before do
              stub_licensed_features(custom_roles: true)
              allow(group).to receive(:ldap_synced?).and_return(true)
              stub_application_setting(allow_group_owners_to_manage_ldap: true)
              stub_application_setting(lock_memberships_to_ldap: true)
            end

            it { expect_allowed(*permissions) }
          end

          context 'when custom_roles feature is disabled' do
            before do
              stub_licensed_features(custom_roles: false)
            end

            it { expect_disallowed(*permissions) }
          end
        end
      end
    end

    describe ':start_trial' do
      let(:policy) { :start_trial }

      where(:role, :eligible_for_trial, :admin_mode, :allowed) do
        :maintainer | false | nil   | false
        :owner      | false | nil   | false
        :admin      | false | true  | false
        :admin      | true  | false | false
      end

      with_them do
        let(:current_user) { public_send(role) }

        before do
          allow(group).to receive(:eligible_for_trial?).and_return(eligible_for_trial)
          enable_admin_mode!(current_user) if admin_mode
        end

        it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
      end
    end
  end

  describe 'compliance framework permissions' do
    shared_examples 'compliance framework permission table' do
      with_them do
        let(:current_user) { public_send(role) }

        before do
          stub_licensed_features(licensed_feature => licensed)
          enable_admin_mode!(current_user) if admin_mode
        end

        it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
      end
    end

    context 'with :admin_compliance_framework' do
      let(:policy) { :admin_compliance_framework }
      let(:licensed_feature) { :custom_compliance_frameworks }
      let(:feature_flag_name) { nil }

      where(:role, :licensed, :admin_mode, :allowed) do
        :owner            | false | nil   | false
        :admin            | true  | false | false
        :security_manager | false | nil   | false
      end

      include_examples 'compliance framework permission table'
    end

    %i[read_compliance_pipeline_configuration update_compliance_pipeline_configuration].each do |permission|
      context "with :#{permission}" do
        let(:policy) { permission }
        let(:licensed_feature) { :evaluate_group_level_compliance_pipeline }

        where(:role, :licensed, :admin_mode, :allowed) do
          :owner            | false | nil   | false
          :admin            | true  | false | false
        end

        include_examples 'compliance framework permission table'
      end
    end
  end

  describe 'view_devops_adoption' do
    let(:current_user) { owner }
    let(:policy) { :view_group_devops_adoption }

    context 'when license does not include the feature' do
      let(:current_user) { admin }

      before do
        stub_licensed_features(group_level_devops_adoption: false)
        enable_admin_mode!(current_user)
      end

      it { expect_disallowed(policy) }
    end

    context 'when license includes the feature and user is not a member' do
      let(:current_user) { non_group_member }

      before do
        stub_licensed_features(group_level_devops_adoption: true)
      end

      it { expect_disallowed(policy) }
    end
  end

  %i[create_devops_adoption_namespace delete_devops_adoption].each do |permission|
    describe permission.to_s do
      let(:current_user) { owner }
      let(:policy) { permission }

      context 'when license does not include the feature' do
        let(:current_user) { admin }

        before do
          stub_licensed_features(group_level_devops_adoption: false)
          enable_admin_mode!(current_user)
        end

        it { expect_disallowed(policy) }
      end

      context 'when license includes the feature and user is not a member' do
        let(:current_user) { non_group_member }

        before do
          stub_licensed_features(group_level_devops_adoption: true)
        end

        it { expect_disallowed(policy) }
      end

      context 'when license plan does not include the feature' do
        where(:role, :allowed) do
          :admin            | true
          :owner            | false
          :reporter         | false
        end

        before do
          stub_licensed_features(group_level_devops_adoption: true)
          allow(group).to receive(:feature_available?).with(:group_level_devops_adoption).and_return(false)
          enable_admin_mode!(current_user) if current_user.admin?
        end

        with_them do
          let(:current_user) { public_send(role) }

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end
    end
  end

  context 'with external audit events' do
    let(:current_user) { owner }

    context 'when license is disabled' do
      before do
        stub_licensed_features(external_audit_events: false)
      end

      it { expect_disallowed(:admin_external_audit_events) }
    end

    context 'when user is not an owner' do
      let(:current_user) { build_stubbed(:user, :auditor) }

      it { expect_disallowed(:admin_external_audit_events) }
    end
  end

  describe 'a pending membership' do
    let_it_be(:user) { create(:user) }

    context 'with a private group' do
      let_it_be(:private_group) { create(:group, :private) }

      subject { described_class.new(user, private_group) }

      where(:role) do
        RolesHelpers.testable_roles(include_owner: true)
      end

      with_them do
        it 'has permission identical to a private group in which the user is not a member' do
          create(:group_member, :awaiting, role, source: private_group, user: user)

          expect_no_permissions_beyond_non_member
        end
      end

      context 'with a project in the group' do
        let_it_be(:project) { create(:project, :private, namespace: private_group) }

        where(:role) do
          RolesHelpers.testable_roles(include_owner: true)
        end

        with_them do
          it 'has permission identical to a private group in which the user is not a member' do
            create(:group_member, :awaiting, role, source: private_group, user: user)

            expect_no_permissions_beyond_non_member
          end
        end
      end
    end

    context 'with a public group' do
      let_it_be(:public_group) { create(:group, :public) }

      subject { described_class.new(user, public_group) }

      where(:role) do
        RolesHelpers.testable_roles(include_owner: true)
      end

      with_them do
        before do
          create(:group_member, :awaiting, role, source: public_group, user: user)
        end

        it { expect_no_permissions_beyond_non_member }
      end
    end

    context 'with a group invited to another group' do
      let_it_be(:group) { create(:group, :public) }
      let_it_be(:other_group) { create(:group, :private) }

      subject { described_class.new(user, other_group) }

      before_all do
        create(:group_group_link, { shared_with_group: group, shared_group: other_group })
      end

      where(:role) do
        RolesHelpers.testable_roles(include_owner: true)
      end

      with_them do
        it 'has permission to the other group as if the user is not a member' do
          create(:group_member, :awaiting, role, source: group, user: user)

          expect_no_permissions_beyond_non_member
        end
      end
    end
  end

  describe 'security compliance policy' do
    context 'when licensed feature is not available' do
      where(role: %w[developer owner])

      with_them do
        let(:current_user) { public_send(role) }

        it 'disallows security policy abilities' do
          expect_disallowed(
            :modify_security_policy,
            :read_security_orchestration_policies,
            :update_security_orchestration_policy_project
          )
        end
      end
    end

    context 'when licensed feature is available' do
      before do
        stub_licensed_features(security_orchestration_policies: true)
      end

      context 'with owner role' do
        let(:current_user) { owner }

        it 'disallows modifying since there is no policy project to push to' do
          expect_disallowed(:modify_security_policy)
        end

        context 'when security_orchestration_policy_configuration is present' do
          let_it_be(:security_policy_management_project) { create(:project) }

          before_all do
            create(:security_orchestration_policy_configuration, project: nil, namespace: group,
              security_policy_management_project: security_policy_management_project)
          end

          it { expect_disallowed(:create_security_policy, :modify_security_policy) }
        end
      end

      context 'when security_orchestration_policy_configuration is present' do
        let_it_be(:security_policy_management_project) { create(:project) }
        let(:current_user) { developer }

        before do
          create(:security_orchestration_policy_configuration, project: nil, namespace: group,
            security_policy_management_project: security_policy_management_project)
        end

        context 'when current_user is developer of security_policy_management_project' do
          before_all do
            security_policy_management_project.add_developer(developer)
          end

          it 'allows modifying existing policy project' do
            expect_allowed(:modify_security_policy)
          end

          it 'disallows creating since policy project already exists' do
            expect_disallowed(:create_security_policy)
          end
        end

        context 'when current_user is not developer of security_policy_management_project' do
          it { expect_disallowed(:modify_security_policy) }
        end
      end
    end

    context 'when only the dependency firewall is enforced' do
      before do
        stub_saas_features(dependency_firewall: true)
        stub_licensed_features(security_orchestration_policies: false, dependency_firewall: true)
        group.namespace_settings.update!(dependency_firewall_enabled: true)
      end

      it 'enforces the dependency firewall for the group' do
        expect(::Security::PolicyAvailability.any_available?(group)).to be(true)
      end

      context 'with owner role' do
        let(:current_user) { owner }

        it 'opens the policy management abilities without the security policies licence' do
          expect_allowed(
            :create_security_policy,
            :read_security_orchestration_policies,
            :update_security_orchestration_policy_project
          )
        end

        context 'when the dependency firewall setting is switched off' do
          before do
            group.namespace_settings.update!(dependency_firewall_enabled: false)
          end

          it 'keeps the gate closed' do
            expect_disallowed(
              :create_security_policy,
              :read_security_orchestration_policies,
              :update_security_orchestration_policy_project
            )
          end
        end
      end

      context 'when security_orchestration_policy_configuration is present' do
        let_it_be(:dependency_firewall_policy_project) { create(:project) }

        let(:current_user) { developer }

        before_all do
          dependency_firewall_policy_project.add_developer(developer)
        end

        before do
          create(:security_orchestration_policy_configuration, project: nil, namespace: group,
            security_policy_management_project: dependency_firewall_policy_project)
        end

        it 'allows modifying the existing policy project' do
          expect_allowed(:modify_security_policy)
        end

        context 'when the dependency firewall setting is switched off' do
          before do
            group.namespace_settings.update!(dependency_firewall_enabled: false)
          end

          it 'withholds modification of the policy project' do
            expect_disallowed(:modify_security_policy)
          end
        end
      end
    end
  end

  describe 'read wiki' do
    context 'when feature is disabled' do
      before do
        stub_licensed_features(group_wikis: false)
      end

      context 'when user is auditor' do
        let(:current_user) { auditor }

        it { expect_disallowed(:read_wiki) }
      end
    end
  end

  describe 'group level compliance features' do
    shared_examples 'group level compliance feature' do |feature, permission|
      context 'when disabled' do
        before do
          stub_licensed_features({ feature => false })
        end

        context 'when user is eligible for access' do
          let(:current_user) { owner }

          it { expect_disallowed(permission) }
        end

        context 'when admin is disallowed', :enable_admin_mode do
          let(:current_user) { admin }

          it { expect_disallowed(permission) }
        end
      end
    end

    describe 'group level compliance dashboard' do
      it_behaves_like 'group level compliance feature', :group_level_compliance_dashboard, :read_compliance_dashboard
    end

    describe 'group level compliance adherence report' do
      it_behaves_like 'group level compliance feature', :group_level_compliance_adherence_report,
        :read_compliance_adherence_report
    end

    describe 'group level compliance violations report' do
      it_behaves_like 'group level compliance feature', :group_level_compliance_violations_report,
        :read_compliance_violations_report
    end
  end

  describe 'user banned from namespace' do
    let_it_be_with_reload(:current_user) { create(:user) }
    let_it_be(:group) { create(:group, :private, developers: current_user) }

    subject { described_class.new(current_user, group) }

    before do
      stub_licensed_features(unique_project_download_limit: true)
    end

    context 'when user is banned' do
      before do
        create(:namespace_ban, user: current_user, namespace: group.root_ancestor)
      end

      it { expect_disallowed(*described_class.own_ability_map.map.keys) }

      context 'when inside a subgroup' do
        let_it_be(:group) { create(:group, :private, :nested) }

        it { expect_disallowed(*described_class.own_ability_map.map.keys) }

        context 'as an owner of the subgroup' do
          before_all do
            group.add_owner(current_user)
          end

          it { expect_disallowed(*described_class.own_ability_map.map.keys) }
        end
      end

      context 'as an admin' do
        let_it_be(:current_user) { admin }

        context 'when admin mode is enabled', :enable_admin_mode do
          it { expect_allowed(:read_group) }
        end
      end

      context 'when group is public' do
        let_it_be(:group) { create(:group, :public) }

        it { expect_disallowed(:read_group) }
      end

      context 'when licensed feature unique_project_download_limit is not available' do
        before do
          stub_licensed_features(unique_project_download_limit: false)
        end

        it { expect_allowed(:read_group) }
      end
    end

    context 'when user is banned from a different top-level group' do
      before do
        create(:namespace_ban, user: current_user, namespace: create(:group))
      end

      it { expect_allowed(:read_group) }
    end
  end

  describe 'ban_group_member' do
    let_it_be(:user) { create(:user) }

    let(:group) { create(:group) }

    subject(:policy) { described_class.new(user, group) }

    where(:unique_project_download_limit_enabled, :is_owner) do
      false | true
      true  | false
    end

    with_them do
      before do
        allow(group).to receive(:unique_project_download_limit_enabled?)
          .and_return(unique_project_download_limit_enabled)
        group.add_owner(user) if is_owner
      end

      it { expect_disallowed(:ban_group_member) }
    end
  end

  describe 'admin_service_accounts' do
    let(:permissions) do
      %i[admin_service_accounts admin_service_account_member create_service_account delete_service_account
        read_service_account update_service_account create_service_account_personal_access_token
        read_service_account_personal_access_token revoke_service_account_personal_access_token
        rotate_service_account_personal_access_token update_service_account_setting]
    end

    context 'when the user is an owner' do
      let(:current_user) { owner }

      context 'when application setting allow_top_level_group_owners_to_create_service_accounts is disabled' do
        before do
          stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: false)
        end

        it 'blocks creating, reading and deleting service accounts but allows the rest', :aggregate_failures do
          expect_allowed(
            :admin_service_accounts, :admin_service_account_member, :update_service_account,
            :create_service_account_personal_access_token, :read_service_account_personal_access_token,
            :revoke_service_account_personal_access_token, :rotate_service_account_personal_access_token,
            :update_service_account_setting
          )
          expect_disallowed(:create_service_account, :delete_service_account, :read_service_account)
        end
      end

      context 'when application setting allow_top_level_group_owners_to_create_service_accounts is enabled' do
        before do
          stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true)
        end

        context 'when trial is active', :saas do
          before do
            allow(group).to receive_messages(trial_active?: true)
          end

          context 'for owner with verified identity' do
            before do
              allow(owner).to receive(:identity_verified?).and_return(true)
            end

            it { expect_allowed(*permissions) }
          end

          context 'for owner without verified identity' do
            before do
              allow(owner).to receive(:identity_verified?).and_return(false)
            end

            it 'allows only reading service accounts', :aggregate_failures do
              expect_disallowed(*(permissions - [:read_service_account]))
              expect_allowed(:read_service_account)
            end
          end
        end

        context 'for subgroup when a trial is active in GitLab.com', :saas do
          subject { described_class.new(current_user, subgroup) }

          before do
            allow(subgroup.root_ancestor).to receive_messages(trial_active?: true)
          end

          context 'for owner with verified identity' do
            before do
              allow(owner).to receive(:identity_verified?).and_return(true)
            end

            it { expect_allowed(*permissions) }
          end

          context 'for owner without verified identity' do
            before do
              allow(owner).to receive(:identity_verified?).and_return(false)
            end

            it 'allows only reading service accounts', :aggregate_failures do
              expect_disallowed(*(permissions - [:read_service_account]))
              expect_allowed(:read_service_account)
            end
          end
        end
      end
    end

    context 'when the user is an instance admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled and a trial is active', :enable_admin_mode do
        before do
          allow(group).to receive_messages(trial_active: true)
        end

        it { expect_allowed(*permissions) }
      end

      context 'when admin mode is not enabled' do
        it { expect_disallowed(*permissions) }
      end
    end
  end

  describe 'access_code_suggestions', :saas do
    # Refind: examples add memberships, and Ai::UserAuthorizer memoizes authorized_root_namespace? per instance.
    let_it_be_with_refind(:current_user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group_with_plan, plan: :premium_plan, guests: current_user) }

    let(:user) { current_user }

    subject(:policy) { described_class.new(user, group) }

    # A real Duo seat instead of stubbing allowed_to_use?, so the enable rule is
    # exercised for real. 'with duo pro addon' gives current_user a seat in group.
    include_context 'with duo pro addon'

    before do
      stub_licensed_features(code_suggestions: true)
      group.namespace_settings.update!(duo_availability: 'default_on')
    end

    it { expect_allowed(:access_code_suggestions) }

    context 'when the user is nil' do
      let(:user) { nil }

      it { expect_disallowed(:access_code_suggestions) }
    end

    context 'when the user has no Duo seat' do
      let_it_be(:user_without_seat) { create(:user, guest_of: group) }

      let(:user) { user_without_seat }

      it { expect_disallowed(:access_code_suggestions) }
    end

    context 'when the user has a seat but is not a member of the private group' do
      let_it_be_with_reload(:group) { create(:group_with_plan, :private, plan: :premium_plan) }

      it { expect_disallowed(:access_code_suggestions) }
    end

    context 'when GitLab Duo is set to "Always off" for the instance' do
      before do
        # Stub the check directly. Setting the real instance values would also
        # cascade duo_features_enabled to the group and hide this rule.
        allow(Gitlab::CurrentSettings).to receive(:duo_never_on?).and_return(true)
      end

      it { expect_disallowed(:access_code_suggestions) }
    end

    context 'when the group has Code Suggestions turned off' do
      before do
        group.namespace_settings.update!(duo_code_suggestions_enabled: false)
      end

      it { expect_disallowed(:access_code_suggestions) }
    end

    # On GitLab.com the license check is always true, so this rule can only be
    # tested on self-managed. Without a license, allowed_to_use? is also false
    # and would hide this rule, so we stub it to true to test the license alone.
    context 'when on self-managed without a Code Suggestions license' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        allow(::GitlabSubscriptions::Duo).to receive(:active_self_managed_gitlab_credits?).and_return(false)
        stub_licensed_features(code_suggestions: false)
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:code_suggestions, root_namespace: group).and_return(true)
        end
      end

      it { expect_disallowed(:access_code_suggestions) }
    end

    context 'when the group has GitLab Duo turned off' do
      before do
        group.namespace_settings.update!(duo_availability: 'never_on')
      end

      it { expect_disallowed(:access_code_suggestions) }
    end

    context 'when the group never changed the setting' do
      before do
        # Reload after the update. The cascading reader caches its value during
        # the save, and a stale `nil` would hide the fallback to the instance.
        group.namespace_settings.update!(duo_features_enabled: nil)
        group.reload
      end

      it 'is allowed, because nil cascades to the instance setting' do
        expect_allowed(:access_code_suggestions)
      end
    end

    it 'checks the seat against the root namespace of the group', :request_store do
      expect(::Ai::UserAuthorizer.for(current_user)).to receive(:allowed_to_use?)
        .with(:code_suggestions, root_namespace: group).and_call_original

      expect_allowed(:access_code_suggestions)
    end

    # The seat stays in `group`. The subject is another top-level group, so that
    # group's Duo access rules decide, not the rules of the seat group.
    context 'when the seat is in a different group than the subject' do
      let_it_be_with_reload(:subject_group) { create(:group, :public) }

      # A new object for each example: some examples add memberships, and Ai::UserAuthorizer memoizes authorized_root_namespace?.
      let(:user) { User.find(current_user.id) }

      subject(:policy) { described_class.new(user, subject_group) }

      before do
        subject_group.namespace_settings.update!(duo_availability: 'default_on')
      end

      it { expect_allowed(:access_code_suggestions) }

      context 'when the subject group restricts GitLab Duo by group membership' do
        let_it_be(:allowed_subgroup) { create(:group, parent: subject_group) }

        before_all do
          create(:ai_namespace_feature_access_rules, :duo_classic,
            root_namespace: subject_group, through_namespace: allowed_subgroup)
        end

        context 'when the user is not a member of the subject group' do
          it 'is allowed, because the rules only apply to members' do
            expect_allowed(:access_code_suggestions)
          end
        end

        context 'when the user is a member of the subject group but not of the allowed subgroup' do
          before_all do
            subject_group.add_guest(current_user)
          end

          it { expect_disallowed(:access_code_suggestions) }
        end

        context 'when the user is a member of the allowed subgroup' do
          before_all do
            allowed_subgroup.add_guest(current_user)
          end

          it { expect_allowed(:access_code_suggestions) }
        end
      end
    end
  end

  describe 'access_duo_classic_chat' do
    let_it_be(:current_user) { create(:user) }

    subject { described_class.new(current_user, group) }

    context 'when on SaaS instance', :saas do
      let_it_be_with_reload(:group) { create(:group_with_plan, plan: :premium_plan) }

      context 'when container is a group with AI enabled' do
        include_context 'with duo features enabled and ai chat available for group on SaaS'

        context 'when user is nil' do
          subject { described_class.new(nil, group) }

          it { expect_disallowed(:access_duo_classic_chat) }
        end

        context 'when user is a member of the group' do
          before_all do
            group.add_guest(current_user)
          end

          it { expect_allowed(:access_duo_classic_chat) }

          context 'when the group does not have an Premium SaaS license' do
            let_it_be(:group) { create(:group) }

            it { expect_disallowed(:access_duo_classic_chat) }
          end
        end

        context 'when the user is not a member but has AI enabled via another group' do
          context 'when user can view group' do
            it 'is allowed' do
              expect_allowed(:access_duo_classic_chat)
            end
          end

          context 'when user cannot view group' do
            before do
              group.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
            end

            it 'is not allowed' do
              expect_disallowed(:access_duo_classic_chat)
            end
          end
        end
      end
    end

    context 'for self-managed', :with_cloud_connector do
      let_it_be_with_reload(:group) { create(:group) }
      let(:policy) { :access_duo_classic_chat }

      context 'when not on .org or .com' do
        where(:enabled_for_user, :duo_features_enabled, :ai_features_banned, :allowed) do
          true  | true  | false | true
          false | false | false | false
          false | true  | false | false
          false | true  | true  | false
        end

        with_them do
          before do
            allow(::Gitlab).to receive(:org_or_com?).and_return(false)
            stub_ee_application_setting(duo_features_enabled: duo_features_enabled, lock_duo_features_enabled: true)
            allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
              allow(authorizer).to receive(:allowed_to_use?).and_return(enabled_for_user)
            end
            allow(::Gitlab::CurrentSettings).to receive(:duo_never_on?).and_return(ai_features_banned)
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
        end
      end
    end
  end

  describe 'access_duo_agentic_chat' do
    shared_examples 'checking for allowed_to_use_for_resource' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use_for_resource?).with(:agentic_chat,
            unit_primitive_name: :duo_chat, root_namespace: group.root_ancestor, resource: group)
            .and_return(allowed_to_use)
        end
      end

      context 'when allowed_to_use is true' do
        let(:allowed_to_use) { true }

        it { expect_allowed(policy) }
      end

      context 'when allowed_to_use is false' do
        let(:allowed_to_use) { false }

        it { expect_disallowed(policy) }
      end
    end

    let_it_be(:current_user) { create(:user) }
    let(:policy) { :access_duo_agentic_chat }

    subject { described_class.new(current_user, group) }

    context 'when on SaaS instance', :saas do
      let_it_be_with_reload(:group) { create(:group_with_plan, plan: :premium_plan) }

      context 'when container is a group with AI enabled' do
        include_context 'with duo features enabled and agentic chat available for group on SaaS'

        context 'when user is a member of the group' do
          before_all do
            group.add_guest(current_user)
          end

          it_behaves_like 'checking for allowed_to_use_for_resource'

          context 'when the group does not have an Premium SaaS license' do
            let_it_be(:group) { create(:group) }

            it { expect_disallowed(policy) }
          end
        end

        # No request context is set, so only the policy subject can tell
        # allowed_to_use which group's access rules apply.
        context 'when the group restricts agentic chat by group membership' do
          let_it_be(:allowed_subgroup) { create(:group, parent: group) }
          let_it_be(:default_namespace) { create(:group, guests: current_user) }

          before_all do
            group.add_guest(current_user)
            create(:ai_namespace_feature_access_rules, :duo_agent_platform,
              root_namespace: group, through_namespace: allowed_subgroup)
          end

          before do
            allow(current_user.user_preference).to receive(:duo_default_namespace_with_fallback)
              .and_return(default_namespace)
          end

          it 'applies the rules of the group, not of the default Duo namespace' do
            expect_disallowed(policy)
          end

          context 'when the user is a member of the allowed subgroup' do
            before_all do
              allowed_subgroup.add_guest(current_user)
            end

            it { expect_allowed(policy) }
          end

          # Access rules are only stored on the top-level group, so a subgroup
          # must be checked against the rules of its root ancestor.
          context 'when the policy subject is a subgroup' do
            let_it_be_with_reload(:subgroup) { create(:group, parent: group) }

            subject { described_class.new(current_user, subgroup) }

            it 'applies the rules of the top-level group' do
              expect_disallowed(policy)
            end

            context 'when the user is a member of the allowed subgroup' do
              before_all do
                allowed_subgroup.add_guest(current_user)
              end

              it { expect_allowed(policy) }

              context 'when the subgroup has Duo features disabled' do
                before do
                  subgroup.namespace_settings.update!(duo_features_enabled: false)
                end

                it 'still applies the setting of the subgroup' do
                  expect_disallowed(policy)
                end
              end
            end
          end
        end

        context 'when the user is not a member but has AI enabled via another group' do
          context 'when user can view group' do
            it_behaves_like 'checking for allowed_to_use_for_resource'
          end

          context 'when user cannot view group' do
            before do
              group.update!(visibility_level: Gitlab::VisibilityLevel::PRIVATE)
            end

            it 'is not allowed' do
              expect_disallowed(policy)
            end
          end
        end

        context 'with customizable permissions' do
          where(:role, :allowed) do
            :guest      | false
            :planner    | false
            :reporter   | false
            :developer  | false
            :maintainer | true
            :owner      | true
          end

          with_them do
            before do
              group.add_member(current_user, role)
              group.ai_settings.update!(minimum_access_level_execute: ::Gitlab::Access::MAINTAINER)
            end

            it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
          end

          context 'when minimum_access_level_execute is enabled for all users' do
            before_all do
              group.add_guest(current_user)
            end

            before do
              group.ai_settings.update!(minimum_access_level_execute: nil)
            end

            it { expect_allowed(policy) }
          end

          context 'when user is an org owner' do
            let_it_be(:current_user) { create(:organization_owner, organization: group.organization).user }

            before do
              group.ai_settings.update!(minimum_access_level_execute: ::Gitlab::Access::GUEST)
            end

            it { expect_allowed(policy) }
          end

          context 'when user is not a member of the public group' do
            context 'when minimum_access_level_execute is enabled for all users' do
              before do
                group.ai_settings.update!(minimum_access_level_execute: nil)
              end

              it { expect_allowed(policy) }
            end

            context 'when minimum_access_level_execute requires membership' do
              before do
                group.ai_settings.update!(minimum_access_level_execute: ::Gitlab::Access::GUEST)
              end

              it { expect_disallowed(policy) }
            end
          end

          context 'when dap_group_customizable_permissions feature flag is disabled' do
            before_all do
              group.add_guest(current_user)
            end

            before do
              stub_feature_flags(dap_group_customizable_permissions: false)
              group.ai_settings.update!(minimum_access_level_execute: ::Gitlab::Access::MAINTAINER)
            end

            it { expect_allowed(policy) }
          end
        end

        context 'when user has both Duo Core and Duo Pro subscriptions' do
          let(:group_with_duo_pro) { group } # due to shared context
          let(:group_with_duo_core) do
            create(:group, name: 'group_with_duo_core').tap do |group|
              create(:gitlab_subscription_add_on_purchase, :duo_core, namespace: group)
              group.namespace_settings.update!(
                duo_core_features_enabled: true,
                duo_features_enabled: true,
                experiment_features_enabled: true)
            end
          end

          before do
            [group_with_duo_pro, group_with_duo_core].each do |namespace|
              namespace.add_guest(current_user)
            end

            allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
          end

          subject(:policy) { described_class.new(current_user, group_with_duo_core) }

          it 'grants agentic access when visiting Duo Core namespace' do
            expect(policy.can?(:access_duo_agentic_chat)).to be(true)
          end
        end
      end
    end

    context 'for self-managed', :with_cloud_connector do
      let_it_be_with_reload(:group) { create(:group) }
      let(:policy) { :access_duo_agentic_chat }

      context 'when not on .org or .com' do
        where(:stage_check_passed, :allowed_to_use, :duo_agent_platform_enabled, :duo_features_enabled,
          :amazon_q_enabled, :ai_features_banned, :allowed) do
          true  | true  | true  | true  | false | false | true
          true  | true  | true  | false | false | false | false
          true  | false | true  | true  | false | false | false
          true  | true  | true  | true  | true  | false | false
          false | true  | true  | false | false | false | false
          false | true  | true  | true  | false | false | false
          false | false | true  | true  | false | false | false
          false | true  | false | true  | true  | false | false
          true  | true  | true  | true  | false | true  | false
        end

        with_them do
          before do
            allow(::Gitlab).to receive(:org_or_com?).and_return(false)
            stub_ee_application_setting(duo_features_enabled: duo_features_enabled, lock_duo_features_enabled: true)
            allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
              allow(authorizer).to receive(:allowed_to_use_for_resource?).with(:agentic_chat,
                unit_primitive_name: :duo_chat, root_namespace: group, resource: group).and_return(allowed_to_use)
            end
            allow(::Ai::AmazonQ).to receive(:enabled?).and_return(amazon_q_enabled)
            allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group,
              :agentic_chat).and_return(stage_check_passed)
            allow(::Ai::DuoWorkflow).to receive(:duo_agent_platform_available?).and_return(duo_agent_platform_enabled)
            allow(::Gitlab::CurrentSettings).to receive(:duo_never_on?).and_return(ai_features_banned)
          end

          it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }

          context 'when current user is nil' do
            let_it_be(:current_user) { nil }

            it { expect_disallowed(:access_duo_agentic_chat) }
          end
        end
      end

      context 'with customizable permissions' do
        include_context 'with duo features enabled and agentic chat available for self-managed'

        context 'when user is a member' do
          where(:role, :allowed) do
            :guest      | false
            :planner    | false
            :reporter   | false
            :developer  | false
            :maintainer | true
            :owner      | true
          end

          with_them do
            before do
              group.add_member(current_user, role)
              Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: ::Gitlab::Access::MAINTAINER)
            end

            it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
          end
        end

        context 'when minimum_access_level_execute is enabled for all users' do
          before_all do
            group.add_guest(current_user)
          end

          before do
            Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: nil)
          end

          it { expect_allowed(policy) }
        end

        context 'when user is an org owner' do
          let_it_be(:current_user) { create(:organization_owner, organization: group.organization).user }

          before do
            Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: ::Gitlab::Access::GUEST)
          end

          it { expect_allowed(policy) }
        end

        context 'when minimum access level is ADMIN' do
          before do
            Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: ::Gitlab::Access::ADMIN)
          end

          context 'with an instance admin', :enable_admin_mode do
            let(:current_user) { admin }

            it { expect_allowed(policy) }
          end

          it 'is disabled for members' do
            group.add_owner(current_user)

            expect_disallowed(policy)
          end
        end

        context 'when the user is not a member of the public group' do
          context 'when minimum_access_level_execute is enabled for all users' do
            before do
              Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: nil)
            end

            it { expect_allowed(policy) }
          end

          context 'when minimum_access_level_execute requires membership' do
            before do
              Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: ::Gitlab::Access::GUEST)
            end

            it { expect_disallowed(policy) }
          end
        end

        context 'when dap_instance_customizable_permissions feature flag is disabled' do
          before do
            stub_feature_flags(dap_instance_customizable_permissions: false)
            Ai::Setting.for_organization(group.organization).update!(minimum_access_level_execute: ::Gitlab::Access::GUEST)
          end

          it { expect_allowed(policy) }
        end
      end
    end
  end

  describe 'create_duo_workflow', :saas do
    let_it_be(:current_user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group_with_plan, :public, plan: :premium_plan) }

    subject { described_class.new(current_user, group) }

    include_context 'with duo features enabled and agentic chat available for group on SaaS'

    context 'when the user is a guest of the group' do
      before_all do
        group.add_guest(current_user)
      end

      it { expect_allowed(:create_duo_workflow) }

      context 'when the user cannot use Agentic Chat in the group' do
        before do
          stub_permissions(access_duo_agentic_chat: false)
        end

        it { expect_disallowed(:create_duo_workflow) }
      end
    end

    # Covers Minimal Access on the group with a role on a project under it.
    context 'when the user is only a member of a project in a subgroup' do
      let_it_be(:subgroup_project) { create(:project, group: create(:group, parent: group)) }

      before_all do
        subgroup_project.add_guest(current_user)
      end

      it { expect_allowed(:create_duo_workflow) }
    end

    context 'when the user is a Minimal Access member of the group' do
      before_all do
        create(:group_member, :minimal_access, user: current_user, source: group)
      end

      before do
        stub_licensed_features(minimal_access_role: true)
      end

      it { expect_disallowed(:create_duo_workflow) }
    end

    context 'when the user can read the public group but is not a member' do
      it 'allows Agentic Chat but not a Duo workflow', :aggregate_failures do
        expect_allowed(:access_duo_agentic_chat)
        expect_disallowed(:create_duo_workflow)
      end
    end
  end

  context 'with access_duo_features' do
    where(:current_user, :duo_features_enabled) do
      ref(:guest) | false
      nil         | true
    end

    with_them do
      before do
        group.namespace_settings.update!(duo_features_enabled: duo_features_enabled)
      end

      it { expect_disallowed(:access_duo_features) }
    end

    context 'when the group is not yet persisted' do
      subject { described_class.new(admin, build(:group)) }

      it { expect_disallowed(:access_duo_features) }
    end

    context 'when the group has Duo features disabled but a descendant has them enabled' do
      let(:current_user) { guest }

      before do
        group.namespace_settings.update!(duo_features_enabled: false)
      end

      context 'with a descendant subgroup that has Duo features enabled' do
        let(:subgroup) { create(:group, :private, parent: group) }

        before do
          subgroup.namespace_settings.update_column(:duo_features_enabled, true)
        end

        it 'does not grant access_duo_features on the parent group' do
          expect_disallowed(:access_duo_features)
        end
      end

      context 'with a descendant project that has Duo features enabled' do
        let(:project) { create(:project, group: group) }

        before do
          project.project_setting.update!(duo_features_enabled: true)
        end

        it 'does not grant access_duo_features on the parent group' do
          expect_disallowed(:access_duo_features)
        end
      end
    end
  end

  describe 'access to group for duo workflow' do
    let_it_be_with_reload(:group) { create(:group, :public) }

    where(:current_user, :token_info, :duo_features_enabled, :allowed) do
      ref(:guest)      | nil                               | true  | true
      ref(:guest)      | { token_scopes: [:ai_workflows] } | true  | true
      ref(:guest)      | { token_scopes: [:ai_workflows] } | false | false
      ref(:guest)      | { token_scopes: [:other_scope] }  | true  | true
      ref(:maintainer) | { token_scopes: [:ai_workflows] } | false | false
    end

    with_them do
      before do
        group.namespace_settings.update!(duo_features_enabled: duo_features_enabled)
        ::Current.token_info = token_info
      end

      it { allowed ? expect_allowed(:read_group) : expect_disallowed(:read_group, :admin_group) }
    end

    context 'when the group has Duo features disabled but a descendant has them enabled' do
      let(:current_user) { guest }

      before do
        group.namespace_settings.update!(duo_features_enabled: false)
        ::Current.token_info = { token_scopes: [:ai_workflows] }
      end

      context 'with a descendant subgroup that has Duo features enabled' do
        let(:subgroup) { create(:group, parent: group) }

        before do
          subgroup.namespace_settings.update_column(:duo_features_enabled, true)
        end

        it 'allows group traversal but not Duo workflow execution', :aggregate_failures do
          expect_allowed(:read_group)
          expect_disallowed(:duo_workflow, :update_duo_workflow_setting)
        end
      end

      context 'with a descendant project that has Duo features enabled' do
        let(:project) { create(:project, group: group) }

        before do
          project.project_setting.update!(duo_features_enabled: true)
        end

        it 'allows group traversal but not Duo workflow execution', :aggregate_failures do
          expect_allowed(:read_group)
          expect_disallowed(:duo_workflow, :update_duo_workflow_setting)
        end
      end

      context 'with no descendant that has Duo features enabled' do
        it 'disallows group traversal and Duo workflow execution', :aggregate_failures do
          expect_disallowed(:read_group)
          expect_disallowed(:duo_workflow, :update_duo_workflow_setting)
        end
      end
    end
  end

  context 'with custom role' do
    include_context 'with custom role in group'

    context 'for a member role with the `read_vulnerability` ability' do
      let(:member_role_abilities) { { read_vulnerability: true } }
      let(:licensed_features) { { security_dashboard: true } }

      let(:allowed_abilities) { [:read_vulnerability, :read_group_security_dashboard] }
      let(:disallowed_abilities) { [:admin_vulnerability, :read_dependency] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:developer, :maintainer, :owner]
    end

    context 'for a member role with the `admin_vulnerability` ability' do
      let(:member_role_abilities) { { read_vulnerability: true, admin_vulnerability: true } }
      let(:licensed_features) { { security_dashboard: true, security_inventory: true } }

      let(:allowed_abilities) do
        [:read_group_security_dashboard, :read_security_inventory, :read_vulnerability, :admin_vulnerability,
          :confirm_vulnerability, :dismiss_vulnerability, :resolve_vulnerability, :revert_vulnerability,
          :update_vulnerability_severity]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:maintainer, :owner]
    end

    context 'for a member role with the `read_dependency` ability' do
      let(:member_role_abilities) { { read_dependency: true } }
      let(:licensed_features) { { dependency_scanning: true, license_scanning: true } }
      let(:allowed_abilities) { [:read_dependency, :read_licenses] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:developer, :maintainer, :owner]
    end

    context 'for a member role with the `read_virtual_registry` ability' do
      let(:member_role_abilities) { { read_virtual_registry: true } }
      let(:allowed_abilities) { %i[read_virtual_registry] }

      # Guests already have :read_virtual_registry via the role YAML, so the
      # custom-role mechanism is only meaningful for sub-Guest access levels.
      it_behaves_like 'custom roles abilities', minimal_access: true

      it_behaves_like 'does not call custom role query', %i[guest planner reporter security_manager developer maintainer owner]
    end

    context 'for a member role with the `admin_group_member` ability' do
      let(:member_role_abilities) { { admin_group_member: true } }
      let(:allowed_abilities) do
        [:admin_group_member, :create_group_member, :read_group_member_invite, :read_member_approval]
      end

      let(:disallowed_abilities) { [:activate_group_member] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]

      context 'with admin_service_account_member' do
        let_it_be(:guest) { create(:user) }
        let_it_be(:group) { create(:group) }
        let_it_be(:role) do
          create(
            :member_role,
            :guest,
            namespace: group,
            admin_group_member: true
          )
        end

        let_it_be(:group_member_guest) do
          create(
            :group_member,
            user: guest,
            source: group,
            access_level: Gitlab::Access::GUEST,
            member_role: role
          )
        end

        before do
          stub_licensed_features(custom_roles: true)
        end

        it { expect_allowed(:admin_service_account_member) }
      end
    end

    context 'for a member role with the `manage_group_access_tokens` ability' do
      let(:member_role_abilities) { { manage_group_access_tokens: true } }
      let(:allowed_abilities) do
        [:read_resource_access_token, :delete_resource_access_token,
          :create_resource_access_token, :rotate_resource_access_token]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]

      context 'when resource access token creation is not allowed' do
        before do
          create_member_role(group_member_guest)
          stub_licensed_features(custom_roles: true)
          group.root_ancestor.namespace_settings.update_column(:resource_access_token_creation_allowed, false)
        end

        it { expect_allowed(:read_resource_access_token, :delete_resource_access_token) }
        it { expect_disallowed(:create_resource_access_token, :rotate_resource_access_token) }
      end

      context 'when resource access tokens feature is unavailable' do
        before do
          create_member_role(group_member_guest)
          stub_licensed_features(custom_roles: true)
          stub_ee_application_setting(personal_access_tokens_disabled?: true)
        end

        it { expect_disallowed(*allowed_abilities) }
      end
    end

    context 'for a member role with the `admin_cicd_variables` ability' do
      let(:member_role_abilities) { { admin_cicd_variables: true } }
      let(:allowed_abilities) { [:admin_cicd_variables] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `admin_protected_environments` ability' do
      let(:member_role_abilities) { { admin_protected_environments: true } }
      let(:allowed_abilities) { [:admin_protected_environments] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `admin_compliance_framework` ability' do
      let(:member_role_abilities) { { read_compliance_dashboard: true, admin_compliance_framework: true } }

      let(:allowed_abilities) do
        [
          :admin_compliance_framework,
          :read_compliance_dashboard,
          :read_compliance_adherence_report,
          :read_compliance_violations_report
        ]
      end

      let(:disallowed_abilities) do
        %i[read_compliance_pipeline_configuration update_compliance_pipeline_configuration]
      end

      context 'when compliance framework feature is available' do
        let(:licensed_features) do
          {
            compliance_framework: true,
            custom_compliance_frameworks: true,
            evaluate_group_level_compliance_pipeline: true,
            group_level_compliance_dashboard: true,
            group_level_compliance_adherence_report: true,
            group_level_compliance_violations_report: true
          }
        end

        it_behaves_like 'custom roles abilities'

        it_behaves_like 'does not call custom role query', [:owner]
      end

      context 'when compliance framework features are unavailable' do
        before do
          create_member_role(group_member_guest)

          stub_licensed_features(
            custom_roles: true,
            custom_compliance_frameworks: false,
            evaluate_group_level_compliance_pipeline: false,
            group_level_compliance_dashboard: false,
            group_level_compliance_adherence_report: false,
            group_level_compliance_violations_report: false
          )
        end

        it { expect_disallowed(*allowed_abilities) }
      end
    end

    context 'for a member role with the `read_compliance_dashboard` ability' do
      let(:member_role_abilities) { { read_compliance_dashboard: true } }

      let(:allowed_abilities) do
        [
          :read_compliance_dashboard,
          :read_compliance_adherence_report,
          :read_compliance_violations_report
        ]
      end

      context 'when compliance framework feature is available' do
        let(:licensed_features) do
          {
            group_level_compliance_dashboard: true,
            group_level_compliance_adherence_report: true,
            group_level_compliance_violations_report: true
          }
        end

        it_behaves_like 'custom roles abilities'

        it_behaves_like 'does not call custom role query', [:owner]
      end
    end

    context 'for a member role with the `archive_subgroup` ability' do
      let(:member_role_abilities) { { archive_subgroup: true } }
      let(:allowed_abilities) { [:archive_group, :view_edit_page] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]

      context 'when the group is a top level group' do
        before do
          create_member_role(parent_group_member_guest)
          stub_licensed_features(custom_roles: true)
        end

        subject { described_class.new(current_user, parent_group) }

        it { expect_disallowed(*allowed_abilities) }
      end
    end

    context 'for a member role with the `remove_group` ability' do
      let(:member_role_abilities) { { remove_group: true } }
      let(:allowed_abilities) { [:remove_group, :view_edit_page] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]

      context 'when the group is a top level group' do
        before do
          create_member_role(parent_group_member_guest)
          stub_licensed_features(custom_roles: true)
        end

        subject { described_class.new(current_user, parent_group) }

        it { expect_disallowed(*allowed_abilities) }
      end
    end

    context 'for a member role with the `admin_push_rules` ability' do
      let(:member_role_abilities) { { admin_push_rules: true } }

      let(:licensed_features) do
        {
          custom_roles: true,
          push_rules: true,
          commit_committer_check: true,
          commit_committer_name_check: true,
          reject_unsigned_commits: true,
          reject_non_dco_commits: true
        }
      end

      let(:allowed_abilities) do
        [
          :read_push_rule,
          :create_push_rule,
          :update_push_rule,
          :delete_push_rule,
          :change_commit_committer_check,
          :change_commit_committer_name_check,
          :change_reject_unsigned_commits,
          :change_reject_non_dco_commits
        ]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:maintainer, :owner]
    end

    context 'for a member role with the `manage_security_policy_link` ability' do
      let(:member_role_abilities) { { manage_security_policy_link: true } }
      let(:licensed_features) { { security_orchestration_policies: true } }

      let(:allowed_abilities) do
        [:read_security_orchestration_policies, :read_security_orchestration_policy_project,
          :update_security_orchestration_policy_project]
      end

      let(:disallowed_abilities) do
        [:modify_security_policy]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `admin_web_hook` ability' do
      let(:member_role_abilities) { { admin_web_hook: true } }
      let(:allowed_abilities) do
        [
          :create_webhook, :read_webhook, :update_webhook, :delete_webhook,
          :test_webhook, :update_webhook_url_variable, :delete_webhook_url_variable, :update_webhook_custom_header,
          :delete_webhook_custom_header, :read_webhook_event, :resend_webhook_event
        ]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `manage_deploy_tokens` ability' do
      let(:member_role_abilities) { { manage_deploy_tokens: true } }

      let(:allowed_abilities) do
        [:read_deploy_token, :create_deploy_token, :delete_deploy_token, :view_edit_page]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `manage_merge_request_settings` ability' do
      let(:member_role_abilities) { { read_code: true, manage_merge_request_settings: true } }
      let(:allowed_abilities) { [:update_merge_request_setting, :view_edit_page] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]

      context 'when the group is a top level group and the `merge_request_approvers` feature is available' do
        before do
          create_member_role(parent_group_member_guest)
          stub_licensed_features(custom_roles: true, merge_request_approvers: true)
        end

        subject { described_class.new(current_user, parent_group) }

        it 'allows the merge request approval settings permissions' do
          expect_allowed(
            :read_merge_request_approval_setting,
            :update_merge_request_approval_setting
          )
        end
      end
    end

    context 'for a member role with the `admin_runners` ability' do
      let(:member_role_abilities) { { read_runners: true, admin_runners: true } }
      let(:allowed_abilities) do
        [
          :create_runners,
          :read_group_all_available_runners,
          :read_runners,
          :update_runners_setting
        ]
      end

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `admin_integrations` ability' do
      let(:member_role_abilities) { { admin_integrations: true } }

      let(:allowed_abilities) { [:delete_integration, :read_integration, :update_integration] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:owner]
    end

    context 'for a member role with the `read_crm_contact` ability' do
      let(:member_role_abilities) { { read_crm_contact: true } }
      let(:allowed_abilities) { [:read_crm_contact] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:planner, :reporter, :developer, :maintainer, :owner]
    end

    context 'for a member role with the `read_runners` ability' do
      let(:member_role_abilities) { { read_runners: true } }
      let(:allowed_abilities) { [:read_runners, :read_group_all_available_runners] }

      it_behaves_like 'custom roles abilities'

      it_behaves_like 'does not call custom role query', [:security_manager, :maintainer, :owner]
    end

    context 'for a member role with the `admin_security_attributes` ability' do
      let(:member_role_abilities) { { admin_security_attributes: true, read_security_attribute: true } }

      context 'when security_attributes feature is available' do
        let(:allowed_abilities) { [:admin_security_attributes] }
        let(:licensed_features) { { security_attributes: true } }

        it_behaves_like 'custom roles abilities'

        it_behaves_like 'does not call custom role query', [:maintainer, :owner, :security_manager]
      end

      context 'when security_attributes feature is not available' do
        let(:disallowed_abilities) { [:admin_security_attributes, :read_security_attribute] }
        let(:licensed_features) { { security_attributes: false } }

        it_behaves_like 'custom roles abilities'
      end
    end

    context 'for a member role with `pull_container_image` ability' do
      let(:member_role_abilities) { { pull_container_image: true } }
      let(:allowed_abilities) { [:read_container_image] }

      it_behaves_like 'custom roles abilities'
    end
  end

  describe ':destroy_group policy' do
    context 'when default_project_deletion_protection is set to true' do
      before do
        stub_application_setting(default_project_deletion_protection: true)
        stub_licensed_features(custom_roles: true)
      end

      context 'with admin', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_allowed(:remove_group) }
      end

      context 'with owner' do
        let(:current_user) { owner }

        context 'when group is empty' do
          it { expect_allowed(:remove_group) }
        end

        context 'when group has only inactive project' do
          let_it_be(:project_marked_for_deletion) do
            create(:project, group: group, marked_for_deletion_at: Time.current)
          end

          let_it_be(:project_archived) do
            create(:project, group: group, archived: true)
          end

          it { expect_allowed(:remove_group) }
        end

        context 'when group has at least one active project' do
          let_it_be(:project) do
            create(:project, group: group)
          end

          it { expect_disallowed(:remove_group) }
        end
      end
    end
  end

  context 'for :read_limit_alert when the user is not a member of the group' do
    let(:current_user) { non_group_member }

    it { expect_disallowed(:read_limit_alert) }
  end

  context 'with saved replies permissions' do
    let(:current_user) { owner }

    context 'when no license is present' do
      before do
        stub_licensed_features(group_saved_replies: false)
      end

      it 'disallows saved replies actions' do
        expect_disallowed(:read_saved_reply, :create_saved_reply, :update_saved_reply, :delete_saved_reply)
      end
    end
  end

  describe 'read_runner_cloud_provisioning_info policy' do
    let(:current_user) { maintainer }

    it { expect_disallowed(:read_runner_cloud_provisioning_info) }
  end

  describe 'read_runner_gke_provisioning_info policy' do
    let(:current_user) { maintainer }

    it { expect_disallowed(:read_runner_gke_provisioning_info) }
  end

  describe 'provision_cloud_runner policy' do
    let(:current_user) { maintainer }

    it { expect_disallowed(:provision_cloud_runner) }
  end

  describe 'provision_gke_runner policy' do
    let(:current_user) { maintainer }

    it { expect_disallowed(:provision_gke_runner) }
  end

  describe 'read_jobs_statistics' do
    let(:current_user) { maintainer }

    it { expect_disallowed(:read_jobs_statistics) }
  end

  describe 'read_runner_usage' do
    let(:current_user) { maintainer }

    where(:licensed, :clickhouse_configured) do
      false | true
      true  | false
    end

    with_them do
      before do
        stub_licensed_features(runner_performance_insights_for_namespace: licensed)

        allow(::Gitlab::ClickHouse).to receive(:configured?).and_return(clickhouse_configured)
      end

      it { expect_disallowed(:read_runner_usage) }
    end
  end

  describe 'enable_secret_push_protection' do
    using RSpec::Parameterized::TableSyntax

    where(:current_user) do
      [ref(:owner), ref(:security_manager)]
    end

    with_them do
      before do
        stub_licensed_features(secret_push_protection: false)
      end

      it { expect_disallowed(:enable_secret_push_protection) }
    end
  end

  describe 'update_secret_detection_validity_check' do
    using RSpec::Parameterized::TableSyntax

    where(:current_user, :licensed, :allowed) do
      ref(:owner)            | true  | true
      ref(:maintainer)       | true  | true
      ref(:security_manager) | true  | true
      ref(:developer)        | true  | false
      ref(:owner)            | false | false
      ref(:maintainer)       | false | false
      ref(:developer)        | false | false
      ref(:security_manager) | false | false
    end

    with_them do
      before do
        stub_licensed_features(secret_detection_validity_checks: licensed)
      end

      it { allowed ? expect_allowed(:update_secret_detection_validity_check) : expect_disallowed(:update_secret_detection_validity_check) }
    end

    describe 'when the group does not have the correct license' do
      let(:current_user) { owner }

      it { expect_disallowed(:update_secret_detection_validity_check) }
    end
  end

  describe 'bulk_admin_epic' do
    context 'when epics feature is not available' do
      before do
        stub_licensed_features(epics: false)
      end

      context 'when user is planner or owner' do
        where(role: %w[planner owner])

        with_them do
          let(:current_user) { public_send(role) }

          it { expect_disallowed(:bulk_admin_epic) }
        end
      end
    end
  end

  describe 'generate_description' do
    context "when feature is authorized" do
      before do
        stub_licensed_features(epics: true)

        allow_next_instance_of(::Gitlab::Llm::FeatureAuthorizer) do |instance|
          allow(instance).to receive(:allowed?).and_return(true)
        end
      end

      context 'with planner+' do
        let(:current_user) { planner }

        context 'when user can create issue' do
          it { expect_allowed(:generate_description) }
        end
      end

      context 'with guest' do
        let(:current_user) { guest }

        it { expect_disallowed(:generate_description) }
      end
    end

    context "when feature is not authorized" do
      let(:current_user) { owner }

      before do
        allow_next_instance_of(::Gitlab::Llm::FeatureAuthorizer) do |instance|
          allow(instance).to receive(:allowed?).and_return(false)
        end
      end

      it { expect_disallowed(:generate_description) }
    end
  end

  describe 'access_ai_review_mr' do
    let(:current_user) { owner }

    where(:duo_features_enabled, :allowed_to_use, :allowed) do
      false  | false | false
      true   | false | false
      false  | true  | false
      true   | true  | true
    end

    with_them do
      before do
        allow(group).to receive(:duo_features_enabled).and_return(duo_features_enabled)

        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:review_merge_request, licensed_feature: :review_merge_request, root_namespace: group.root_ancestor)
            .and_return(allowed_to_use)
        end
      end

      it { allowed ? expect_allowed(:access_ai_review_mr) : expect_disallowed(:access_ai_review_mr) }
    end
  end

  describe 'admin custom roles', :enable_admin_mode do
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:user) { create(:user) }

    subject { described_class.new(user, group) }

    where(:custom_admin_permission, :feature_available, :permissions, :allowed) do
      :read_admin_cicd   | false | [:read_group_metadata] | false
      :read_admin_cicd   | true  | [:read_group_metadata] | true
      :read_admin_groups | false | [:read_group_metadata] | false
      :read_admin_groups | true  | [:read_group_metadata] | true
    end

    with_them do
      before do
        create(:admin_member_role, custom_admin_permission, user: user)

        stub_licensed_features(custom_roles: feature_available)
      end

      it { allowed ? expect_allowed(*permissions) : expect_disallowed(*permissions) }
    end
  end

  describe 'admin_group_model_selection' do
    let(:is_saas) { true }
    let(:namespace_duo_enabled) { true }
    let(:with_self_hosted) { false }
    let(:amazon_q_enabled) { false }

    before do
      stub_saas_features(gitlab_com_subscriptions: is_saas)
      allow(::Ai::Setting).to receive(:self_hosted?).and_return(with_self_hosted)
      allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_enabled)
      allow(group).to receive(:has_free_or_no_subscription?).and_return(false)

      group.namespace_settings.update!(duo_features_enabled: namespace_duo_enabled)
    end

    context 'when user can not admin the group' do
      let(:current_user) { maintainer }

      it { expect_disallowed(:admin_group_model_selection) }
    end

    context 'with sub-groups' do
      let(:current_user) { owner }
      let_it_be(:parent_group) { create(:group) }
      let_it_be_with_refind(:group) { create(:group, parent: parent_group) }

      it { expect_disallowed(:admin_group_model_selection) }
    end

    context 'when group has a free or no subscription' do
      let(:current_user) { owner }

      before do
        allow(group).to receive(:has_free_or_no_subscription?).and_return(true)
      end

      it { expect_disallowed(:admin_group_model_selection) }
    end

    context 'when user can admin the group' do
      let(:current_user) { owner }

      where(:amazon_q_enabled, :is_saas, :namespace_duo_enabled, :with_self_hosted, :allowed) do
        false | false | false | false | false
        false | false | false | true  | false
        false | true  | false | false | false
        false | true  | false | true  | false
        false | false | true  | false | false
        false | true  | true  | true  | false
        true  | true  | true  | false | false
        false | true  | true  | false | true
      end

      with_them do
        it { allowed ? expect_allowed(:admin_group_model_selection) : expect_disallowed(:admin_group_model_selection) }
      end
    end
  end

  describe 'model_selection_allowlist' do
    let(:is_saas) { true }
    let(:namespace_duo_enabled) { true }
    let(:with_self_hosted) { false }
    let(:amazon_q_enabled) { false }

    before do
      stub_saas_features(gitlab_com_subscriptions: is_saas)
      allow(::Ai::Setting).to receive(:self_hosted?).and_return(with_self_hosted)
      allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_enabled)
      allow(group).to receive(:has_free_or_no_subscription?).and_return(false)

      group.namespace_settings.update!(duo_features_enabled: namespace_duo_enabled)
    end

    context 'when user is a maintainer' do
      let(:current_user) { maintainer }

      it { expect_disallowed(:read_model_selection_allowlist, :update_model_selection_allowlist) }
    end

    context 'with sub-groups' do
      let(:current_user) { owner }
      let_it_be(:parent_group) { create(:group) }
      let_it_be_with_refind(:group) { create(:group, parent: parent_group) }

      it { expect_disallowed(:read_model_selection_allowlist, :update_model_selection_allowlist) }
    end

    context 'when group has a free or no subscription' do
      let(:current_user) { owner }

      before do
        allow(group).to receive(:has_free_or_no_subscription?).and_return(true)
      end

      it { expect_disallowed(:read_model_selection_allowlist, :update_model_selection_allowlist) }
    end

    context 'when user is an owner' do
      let(:current_user) { owner }

      where(:is_saas, :namespace_duo_enabled, :with_self_hosted, :amazon_q_enabled, :allowlist_accessible) do
        false | true  | false | false | false
        true  | false | false | false | false
        true  | true  | true  | false | false
        true  | true  | false | true  | false
        true  | true  | false | false | true
      end

      with_them do
        it 'matches expected access for read and update' do
          if allowlist_accessible
            expect_allowed(:read_model_selection_allowlist, :update_model_selection_allowlist)
          else
            expect_disallowed(:read_model_selection_allowlist, :update_model_selection_allowlist)
          end
        end
      end
    end
  end

  describe 'update_knowledge_graph_setting', :saas_gitlab_com_subscriptions do
    before do
      stub_licensed_features(orbit: true)
    end

    context 'when on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      context 'when admin with admin mode', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_allowed(:update_knowledge_graph_setting) }
      end

      context 'when admin without admin mode' do
        let(:current_user) { admin }

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end

      context 'when user is an owner' do
        let(:current_user) { owner }

        it { expect_allowed(:update_knowledge_graph_setting) }
      end

      context 'when user is a maintainer' do
        let(:current_user) { maintainer }

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end

      context 'when user is a guest' do
        let(:current_user) { guest }

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end

      context 'when orbit license is not available' do
        let(:current_user) { owner }

        before do
          stub_licensed_features(orbit: false)
        end

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end

      context 'when group is not a root namespace' do
        let_it_be(:subgroup) { create(:group, :private, parent: group) }
        let(:current_user) { owner }

        subject { described_class.new(current_user, subgroup) }

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end
    end

    context 'when on SaaS' do
      context 'when admin without admin mode' do
        let(:current_user) { admin }

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end

      context 'when orbit license is not available' do
        let(:current_user) { owner }

        before do
          stub_licensed_features(orbit: false)
        end

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end

      context 'when a Free group has an active orbit_promo add-on' do
        let(:current_user) { owner }

        before do
          stub_licensed_features(orbit: false)
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
        end

        it { expect_allowed(:update_knowledge_graph_setting) }
      end

      context 'when a Free group has an expired orbit_promo add-on' do
        let(:current_user) { owner }

        before do
          stub_licensed_features(orbit: false)
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, :expired, namespace: group)
        end

        it { expect_disallowed(:update_knowledge_graph_setting) }

        context 'when Orbit is still on for the group' do
          before do
            create(:knowledge_graph_enabled_namespace, namespace: group)
          end

          it { expect_allowed(:update_knowledge_graph_setting) }
        end
      end

      context 'when group is not a root namespace' do
        let_it_be(:subgroup) { create(:group, :private, parent: group) }
        let(:current_user) { owner }

        subject { described_class.new(current_user, subgroup) }

        it { expect_disallowed(:update_knowledge_graph_setting) }
      end
    end
  end

  describe 'read_orbit_setting' do
    let(:current_user) { owner }

    context 'for an owner of a root group' do
      context 'when the group is licensed for Orbit' do
        before do
          stub_licensed_features(orbit: true)
        end

        it { expect_allowed(:read_orbit_setting) }
      end

      context 'when the group is on a Free plan' do
        before do
          stub_licensed_features(orbit: false)
        end

        it { expect_allowed(:read_orbit_setting) }
      end
    end

    context 'when the user is a maintainer' do
      let(:current_user) { maintainer }

      it { expect_disallowed(:read_orbit_setting) }
    end

    context 'when the group is a subgroup' do
      let_it_be(:subgroup) { create(:group, :private, parent: group) }

      subject { described_class.new(current_user, subgroup) }

      it { expect_disallowed(:read_orbit_setting) }
    end
  end

  describe 'update_duo_in_slack' do
    let(:current_user) { owner }

    it { expect_allowed(:update_duo_in_slack) }

    context 'when the group is a subgroup' do
      let_it_be(:subgroup) { create(:group, :private, parent: group) }

      subject { described_class.new(current_user, subgroup) }

      it { expect_disallowed(:update_duo_in_slack) }
    end

    context 'when the group is archived' do
      before do
        group.namespace_settings.update!(archived: true)
      end

      it { expect_disallowed(:update_duo_in_slack) }
    end

    context 'when the group is scheduled for deletion' do
      let_it_be(:scheduled_group) { create(:group, :private, :deletion_scheduled, owners: owner) }

      subject { described_class.new(current_user, scheduled_group) }

      it { expect_disallowed(:update_duo_in_slack) }
    end
  end

  describe 'read_orbit_trial', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }

    before do
      stub_licensed_features(orbit: true)
    end

    context 'when user is an admin without admin mode' do
      let(:current_user) { admin }

      it { expect_disallowed(:read_orbit_trial) }
    end

    context 'when on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it { expect_disallowed(:read_orbit_trial) }
    end

    context 'when on self-managed with the instance trial' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        create_current_license(cloud_licensing_enabled: true)
      end

      it { expect_allowed(:read_orbit_trial) }

      context 'when the group is not a root namespace' do
        let_it_be(:subgroup) { create(:group, :private, parent: group) }

        subject { described_class.new(current_user, subgroup) }

        it { expect_disallowed(:read_orbit_trial) }
      end
    end

    context 'when the orbit license is not available' do
      before do
        stub_licensed_features(orbit: false)
      end

      it { expect_disallowed(:read_orbit_trial) }
    end

    context 'when the group has an active orbit_promo add-on' do
      before do
        create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
      end

      it { expect_disallowed(:read_orbit_trial) }
    end

    context 'when the group is not a root namespace' do
      let_it_be(:subgroup) { create(:group, :private, parent: group) }

      subject { described_class.new(current_user, subgroup) }

      it { expect_disallowed(:read_orbit_trial) }
    end
  end

  describe 'start_orbit_trial', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }

    before do
      stub_licensed_features(orbit: true)
    end

    it { expect_allowed(:start_orbit_trial) }

    context 'when the group already has a beta enrollment' do
      before do
        create(:orbit_namespace_enrollment, :beta, namespace: group)
      end

      it { expect_allowed(:start_orbit_trial) }
    end

    context 'when the group has an active orbit_promo add-on' do
      before do
        create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the group already has a trial enrollment' do
      before do
        create(:orbit_namespace_enrollment, namespace: group)
      end

      it { expect_allowed(:start_orbit_trial) }
    end

    context 'when on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when on self-managed with the instance trial' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        create_current_license(cloud_licensing_enabled: true)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the orbit license is not available' do
      before do
        stub_licensed_features(orbit: false)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the group is not a root namespace' do
      let_it_be(:subgroup) { create(:group, :private, parent: group) }

      subject { described_class.new(current_user, subgroup) }

      it { expect_disallowed(:start_orbit_trial) }
    end
  end

  describe 'update_ai_domain_settings' do
    context 'when group has a parent (is a subgroup)' do
      subject { described_class.new(current_user, subgroup) }

      let(:current_user) { owner }

      it { expect_disallowed(:update_ai_domain_settings) }
    end
  end

  describe 'read_anthropic_compliance_integration' do
    subject { described_class.new(current_user, group) }

    let(:policy) { :read_anthropic_compliance_integration }

    let(:current_user) { owner }

    it { expect_allowed(policy) }

    context 'when the user is an admin' do
      let(:current_user) { admin }

      it { expect_disallowed(policy) }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_allowed(policy) }
      end
    end

    context 'when the group is a subgroup' do
      subject { described_class.new(owner, subgroup) }

      it { expect_disallowed(policy) }
    end

    context 'when the claude_code_compliance_api_ingestion feature flag is disabled' do
      before do
        stub_feature_flags(claude_code_compliance_api_ingestion: false)
      end

      it { expect_disallowed(policy) }
    end
  end

  describe 'create_anthropic_compliance_integration' do
    subject { described_class.new(current_user, group) }

    let(:policy) { :create_anthropic_compliance_integration }

    let(:current_user) { owner }

    it { expect_allowed(policy) }

    context 'when the user is an admin' do
      let(:current_user) { admin }

      it { expect_disallowed(policy) }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_allowed(policy) }
      end
    end

    context 'when the group is a subgroup' do
      subject { described_class.new(owner, subgroup) }

      it { expect_disallowed(policy) }
    end

    context 'when the claude_code_compliance_api_ingestion feature flag is disabled' do
      before do
        stub_feature_flags(claude_code_compliance_api_ingestion: false)
      end

      it { expect_disallowed(policy) }
    end

    context 'when the group is archived' do
      before do
        group.namespace_settings.update!(archived: true)
      end

      it { expect_disallowed(policy) }
    end
  end

  %i[
    update_anthropic_compliance_integration
    delete_anthropic_compliance_integration
  ].each do |permission|
    describe permission.to_s do
      subject { described_class.new(current_user, group) }

      let(:policy) { permission }

      let(:current_user) { owner }

      it { expect_allowed(policy) }

      context 'when the user is an admin' do
        let(:current_user) { admin }

        it { expect_disallowed(policy) }

        context 'when admin mode is enabled', :enable_admin_mode do
          it { expect_allowed(policy) }
        end
      end

      context 'when the group is a subgroup' do
        subject { described_class.new(owner, subgroup) }

        it { expect_disallowed(policy) }
      end

      context 'when the claude_code_compliance_api_ingestion feature flag is disabled' do
        before do
          stub_feature_flags(claude_code_compliance_api_ingestion: false)
        end

        it { expect_disallowed(policy) }
      end

      context 'when the group is archived' do
        before do
          group.namespace_settings.update!(archived: true)
        end

        it { expect_disallowed(policy) }
      end
    end
  end

  describe 'update_ai_tool_rule' do
    context 'when duo_features_enabled is false' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false)
      end

      context 'when user is an owner' do
        let(:current_user) { owner }

        it { expect_disallowed(:update_ai_tool_rule, :read_ai_tool_rule) }
      end
    end
  end

  describe 'block_ai_catalog_mcp_server' do
    context 'when duo_features_enabled is false' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false)
      end

      context 'when user is an owner' do
        let(:current_user) { owner }

        it { expect_disallowed(:block_ai_catalog_mcp_server) }
      end
    end
  end

  describe 'duo_workflow' do
    let(:policy) { :duo_workflow }

    where(:stage_check_available, :duo_features_enabled, :current_user, :allowed) do
      true  | true  | ref(:owner)      | true
      true  | true  | ref(:maintainer) | true
      true  | true  | ref(:developer)  | true
      true  | true  | ref(:planner)    | false
      true  | true  | ref(:reporter)   | false
      true  | true  | ref(:guest)      | false
      false | true  | ref(:owner)      | false
      false | true  | ref(:developer)  | false
      false | false | ref(:owner)      | false
      false | false | ref(:developer)  | false
      true  | false | ref(:owner)      | false
      true  | false | ref(:developer)  | false
    end

    with_them do
      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group,
          :duo_workflow).and_return(stage_check_available)
        allow(group).to receive(:duo_features_enabled).and_return(duo_features_enabled)
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:duo_agent_platform, root_namespace: group.root_ancestor)
            .and_return(true)
        end
      end

      it { allowed ? expect_allowed(:duo_workflow) : expect_disallowed(:duo_workflow) }
    end

    context 'when user is not allowed to use duo_agent_platform' do
      before do
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:duo_agent_platform, root_namespace: group.root_ancestor)
            .and_return(false)
        end
      end

      let(:current_user) { developer }

      it { expect_disallowed(:duo_workflow) }
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
        allow(group).to receive(:duo_features_enabled).and_return(true)
      end

      it { expect_disallowed(:duo_workflow) }
    end

    context 'when an autonomous service account asks for a group' do
      include_context 'with scheduled triggers available'

      let_it_be(:autonomous_sa) do
        create(:user, :service_account, composite_identity_enforced: false, developer_of: group)
      end

      let(:current_user) { autonomous_sa }

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
        allow(group).to receive(:duo_features_enabled).and_return(true)
        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?).and_return(false)
        end

        trigger_project = create(:project, group: group)
        create(:ai_flow_trigger, :for_catalog_consumer, project: trigger_project,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:scheduled]],
          autonomous_service_account: autonomous_sa)
      end

      it { expect_disallowed(:duo_workflow) }
    end

    context 'when user is a composite identity service account', :request_store do
      let_it_be(:scoped_user) { create(:user) }
      let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }

      before do
        group.add_developer(service_account)
        group.add_developer(scoped_user)
        allow(group).to receive(:duo_features_enabled).and_return(true)
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
        allow(scoped_user).to receive(:allowed_to_use)
          .and_return(Ai::UserAuthorizable::Response.new(allowed?: true, namespace_ids: [], authorized_by_duo_core: false))

        ::Gitlab::Auth::Identity.new(service_account).link!(scoped_user)
      end

      it 'evaluates duo_workflow permission against the scoped human user' do
        policy = described_class.new(service_account, group)

        expect(policy.allowed?(:duo_workflow)).to be(true)
      end

      context 'when the scoped user does not have permission' do
        before do
          allow(scoped_user).to receive(:allowed_to_use)
            .and_return(Ai::UserAuthorizable::Response.new(allowed?: false, namespace_ids: [], authorized_by_duo_core: false))
        end

        it 'denies duo_workflow' do
          policy = described_class.new(service_account, group)

          expect(policy.allowed?(:duo_workflow)).to be(false)
        end
      end
    end

    context 'when two users share a policy cache on the same group' do
      let_it_be(:non_authorized_developer) { create(:user) }

      before do
        group.add_developer(non_authorized_developer)
        allow(group).to receive(:duo_features_enabled).and_return(true)
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
        allow_next_instance_of(::Ai::UserAuthorizer, developer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:duo_agent_platform, root_namespace: group.root_ancestor).and_return(true)
        end
        allow_next_instance_of(::Ai::UserAuthorizer, non_authorized_developer) do |authorizer|
          allow(authorizer).to receive(:allowed_to_use?)
            .with(:duo_agent_platform, root_namespace: group.root_ancestor).and_return(false)
        end
      end

      it 'does not use cached policy for non-authorized user', :aggregate_failures do
        shared_cache = {}
        authorized_policy = described_class.new(developer, group, cache: shared_cache)
        unauthorized_policy = described_class.new(non_authorized_developer, group, cache: shared_cache)

        expect(authorized_policy.allowed?(:duo_workflow)).to be(true)
        expect(unauthorized_policy.allowed?(:duo_workflow)).to be(false)
      end
    end
  end

  describe 'update_duo_workflow_setting' do
    let(:policy) { :update_duo_workflow_setting }

    context 'when duo_features is not enabled for the group' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false)
      end

      let(:current_user) { owner }

      it { expect_disallowed(policy) }
    end

    context 'when duo_features is enabled for the group' do
      before do
        group.namespace_settings.update!(duo_features_enabled: true)

        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
      end

      context 'when stage check says workflow is not available' do
        before do
          allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(false)
        end

        let(:current_user) { owner }

        it { expect_disallowed(policy) }
      end

      context 'when stage check says workflow is available' do
        before do
          allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
        end

        context 'when user cannot use duo_agent_platform' do
          let(:current_user) { owner }

          it { expect_disallowed(policy) }
        end

        context 'when user can use duo_agent_platform' do
          before do
            allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
              allow(authorizer).to receive(:allowed_to_use?).and_return(true)
            end
          end

          where(:role, :allowed) do
            :guest      | false
            :planner    | false
            :reporter   | false
            :developer  | false
            :maintainer | false
            :owner      | true
          end

          with_them do
            let(:current_user) { public_send(role) }

            it { allowed ? expect_allowed(policy) : expect_disallowed(policy) }
          end
        end
      end
    end
  end

  describe 'summarize_comments' do
    subject(:policy) { described_class.new(current_user, group) }

    before do
      stub_licensed_features(epics: true)
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      it { expect_disallowed(:summarize_comments) }
    end

    context 'when user is logged in' do
      using RSpec::Parameterized::TableSyntax

      let_it_be(:user) { create(:user) }
      let(:current_user) { user }

      where(:authorizer_allowed, :can_read_group, :expected) do
        true  | true  | true
        true  | false | false
        false | true  | false
        false | false | false
      end

      with_them do
        let(:authorizer) { instance_double(::Gitlab::Llm::FeatureAuthorizer) }

        before do
          allow(::Gitlab::Llm::FeatureAuthorizer).to receive(:new).and_return(authorizer)
          allow(authorizer).to receive(:allowed?).and_return(authorizer_allowed)

          group.add_guest(user) if can_read_group
        end

        it { is_expected.to public_send("be_#{expected ? 'allowed' : 'disallowed'}", :summarize_comments) }
      end

      context 'when verifying FeatureAuthorizer parameters' do
        let(:authorizer) { instance_double(::Gitlab::Llm::FeatureAuthorizer) }

        before do
          allow(::Gitlab::Llm::FeatureAuthorizer).to receive(:new).and_return(authorizer)
          allow(authorizer).to receive(:allowed?).and_return(true)
          group.add_guest(user)
        end

        it 'creates FeatureAuthorizer with correct parameters' do
          expect(::Gitlab::Llm::FeatureAuthorizer).to receive(:new).with(
            container: group,
            feature_name: :summarize_comments,
            user: user
          ).and_return(authorizer)

          policy.allowed?(:summarize_comments)
        end
      end
    end
  end

  describe 'security inventory' do
    context 'when security inventory is not available' do
      before do
        stub_licensed_features(security_inventory: false)
      end

      context 'when user is developer' do
        let(:current_user) { developer }

        it { expect_disallowed(:read_security_inventory) }
      end
    end
  end

  describe 'security attributes' do
    context 'when security attributes are not available' do
      before do
        stub_licensed_features(security_attributes: false)
      end

      where(role: %i[maintainer security_manager])

      with_them do
        let(:current_user) { public_send(role) }

        it { expect_disallowed(:admin_security_attributes, :read_security_attribute) }
      end
    end
  end

  it_behaves_like 'sets Security Configuration Profiles permissions for the group'

  describe 'AI flow trigger abilities' do
    let(:current_user) { maintainer }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:allowed_to_use?).and_return(true)
      end
    end

    it 'allows reading and managing flow triggers' do
      expect_allowed(
        :read_ai_flow_trigger,
        :create_ai_flow_trigger, :update_ai_flow_trigger, :delete_ai_flow_trigger
      )
    end

    context 'when ai_catalog_group_inherited_consumers is disabled' do
      before do
        stub_feature_flags(ai_catalog_group_inherited_consumers: false)
      end

      it 'disallows reading and managing flow triggers' do
        expect_disallowed(
          :read_ai_flow_trigger,
          :create_ai_flow_trigger, :update_ai_flow_trigger, :delete_ai_flow_trigger
        )
      end
    end
  end

  describe 'AI catalog abilities' do
    let(:ai_catalog_available) { true }
    let(:flows_available) { true }
    let(:third_party_flows_available) { true }
    let(:foundational_flows_available) { true }
    let(:duo_features_enabled) { true }

    shared_examples 'no permissions when StageCheck :ai_catalog is false' do
      let(:ai_catalog_available) { false }
      let(:duo_features_enabled) { false }

      before do
        group.namespace_settings.lock_duo_features_enabled = true
      end

      it 'disallows the catalog permissions' do
        expect_disallowed(
          :admin_ai_catalog_item_consumer,
          :create_ai_catalog_agent_item_consumer,
          :create_ai_catalog_flow_item_consumer,
          :create_ai_catalog_skill_item_consumer,
          :create_ai_catalog_third_party_flow_item_consumer,
          :create_ai_flow_trigger,
          :delete_ai_flow_trigger,
          :read_ai_catalog_flow,
          :read_ai_catalog_item,
          :read_ai_catalog_item_consumer,
          :read_ai_catalog_third_party_flow,
          :read_ai_flow_trigger,
          :update_ai_flow_trigger
        )
      end
    end

    shared_examples 'no flow permissions when StageCheck :ai_catalog_flows is false' do
      let(:flows_available) { false }

      it { expect_disallowed(:create_ai_catalog_flow_item_consumer, :read_ai_catalog_flow) }
    end

    shared_examples 'no third party flow permissions when StageCheck :ai_catalog_third_party_flows is false' do
      let(:third_party_flows_available) { false }

      it { expect_disallowed(:create_ai_catalog_third_party_flow_item_consumer, :read_ai_catalog_third_party_flow) }
    end

    shared_examples 'no foundational flow permissions when StageCheck :foundational_flows is false' do
      let(:foundational_flows_available) { false }

      it { expect_disallowed(:read_ai_foundational_flow, :create_ai_foundational_flow_item_consumer) }
    end

    shared_examples 'no permissions when Duo features are not available' do
      let(:duo_features_enabled) { false }

      before do
        group.namespace_settings.lock_duo_features_enabled = true
      end

      it 'disallows the catalog permissions' do
        expect_disallowed(
          :admin_ai_catalog_item_consumer,
          :create_ai_catalog_agent_item_consumer,
          :create_ai_catalog_flow_item_consumer,
          :create_ai_catalog_skill_item_consumer,
          :create_ai_catalog_third_party_flow_item_consumer,
          :create_ai_flow_trigger,
          :delete_ai_flow_trigger,
          :read_ai_catalog_flow,
          :read_ai_catalog_item,
          :read_ai_catalog_item_consumer,
          :read_ai_catalog_third_party_flow,
          :read_ai_flow_trigger,
          :update_ai_flow_trigger
        )
      end
    end

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?)
        .with(group, :ai_catalog).and_return(ai_catalog_available)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group,
        :ai_catalog_flows).and_return(flows_available)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?)
        .with(group, :ai_catalog_third_party_flows).and_return(third_party_flows_available)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?)
        .with(group, :foundational_flows).and_return(foundational_flows_available)
      group.namespace_settings.duo_features_enabled = duo_features_enabled
    end

    context 'when maintainer' do
      let(:current_user) { maintainer }

      it_behaves_like 'no permissions when StageCheck :ai_catalog is false'
      it_behaves_like 'no flow permissions when StageCheck :ai_catalog_flows is false'
      it_behaves_like 'no third party flow permissions when StageCheck :ai_catalog_third_party_flows is false'
      it_behaves_like 'no foundational flow permissions when StageCheck :foundational_flows is false'
      it_behaves_like 'no permissions when Duo features are not available'

      context 'when duo_custom_flows_enabled is false' do
        before do
          group.root_ancestor.namespace_settings.update!(duo_custom_flows_enabled: false)
        end

        it { expect_disallowed(:create_ai_catalog_flow_item_consumer) }
      end

      context 'when duo_external_agents_enabled is false' do
        before do
          allow(group.root_ancestor).to receive(:duo_external_agents_enabled).and_return(false)
        end

        it { expect_disallowed(:create_ai_catalog_third_party_flow_item_consumer) }
      end

      context 'when duo_custom_agents_enabled is false' do
        before do
          group.root_ancestor.namespace_settings.update!(duo_custom_agents_enabled: false)
        end

        it { expect_disallowed(:create_ai_catalog_agent_item_consumer) }
      end

      context 'when the ai_catalog_skills feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_skills: false)
        end

        it { expect_disallowed(:create_ai_catalog_skill_item_consumer) }
      end
    end

    context 'when anonymous' do
      let(:current_user) { anonymous }

      it 'disallows the catalog permissions' do
        expect_disallowed(
          :admin_ai_catalog_item_consumer,
          :create_ai_catalog_agent_item_consumer,
          :create_ai_catalog_flow_item_consumer,
          :create_ai_catalog_third_party_flow_item_consumer,
          :read_ai_catalog_flow,
          :read_ai_catalog_item,
          :read_ai_catalog_item_consumer,
          :read_ai_catalog_third_party_flow
        )
      end

      context 'with a public project in a public group' do
        let_it_be(:group, freeze: false) { create(:group, :public) }
        let_it_be(:project) { create(:project, :public, group: group) }

        it 'disallows reading the catalog' do
          expect_disallowed(:read_ai_catalog_item_consumer, :read_ai_catalog_flow, :read_ai_foundational_flow)
        end
      end
    end

    context 'when non_group_member' do
      let_it_be(:current_user) { non_group_member }

      it 'disallows the catalog permissions' do
        expect_disallowed(
          :admin_ai_catalog_item_consumer,
          :create_ai_catalog_agent_item_consumer,
          :create_ai_catalog_flow_item_consumer,
          :create_ai_catalog_third_party_flow_item_consumer,
          :read_ai_catalog_flow,
          :read_ai_catalog_item,
          :read_ai_catalog_item_consumer,
          :read_ai_catalog_third_party_flow
        )
      end

      context 'when maintainer of a project in the group' do
        let_it_be(:project) { create(:project, maintainers: current_user, group: group) }

        it 'allows reading the catalog only', :aggregate_failures do
          expect_allowed(:read_ai_catalog_item_consumer, :read_ai_catalog_flow, :read_ai_foundational_flow)
          expect_disallowed(
            :admin_ai_catalog_item_consumer,
            :create_ai_catalog_agent_item_consumer,
            :create_ai_catalog_flow_item_consumer,
            :create_ai_catalog_third_party_flow_item_consumer,
            :read_ai_catalog_third_party_flow
          )
        end
      end

      context 'when developer of a project in the group' do
        let_it_be(:project) { create(:project, developers: current_user, group: group) }

        it 'disallows the catalog permissions' do
          expect_disallowed(
            :admin_ai_catalog_item_consumer,
            :create_ai_catalog_agent_item_consumer,
            :create_ai_catalog_flow_item_consumer,
            :create_ai_catalog_third_party_flow_item_consumer,
            :read_ai_catalog_flow,
            :read_ai_catalog_item_consumer,
            :read_ai_catalog_third_party_flow
          )
        end
      end

      context 'when maintainer of a project not in the group' do
        let_it_be(:project) { create(:project, maintainers: current_user) }

        it 'disallows the catalog permissions' do
          expect_disallowed(
            :admin_ai_catalog_item_consumer,
            :create_ai_catalog_agent_item_consumer,
            :create_ai_catalog_flow_item_consumer,
            :create_ai_catalog_third_party_flow_item_consumer,
            :read_ai_catalog_flow,
            :read_ai_catalog_item_consumer,
            :read_ai_catalog_third_party_flow
          )
        end
      end
    end

    describe 'group-based access control' do
      let(:current_user) { maintainer }

      let_it_be(:membership_rule) do
        create(
          :ai_instance_accessible_entity_rules,
          :duo_agent_platform
        )
      end

      it 'calls allowed_to_use_through_namespace? with correct root_namespace parameter' do
        expect_next_instance_of(::Ai::UserAuthorizer, current_user) do |authorizer|
          expect(authorizer).to receive(:allowed_to_use_through_namespace?)
            .with(:ai_catalog, group.root_ancestor).and_return(true)
        end

        expect_allowed(:read_ai_catalog_item_consumer)
      end

      context 'when catalog is available for user' do
        before do
          membership_rule.through_namespace.add_guest(current_user)
        end

        it 'enables the catalog permissions' do
          expect_allowed(:admin_ai_catalog_item_consumer)
          expect_allowed(:read_ai_catalog_item_consumer)
          expect_allowed(:create_ai_catalog_flow_item_consumer)
          expect_allowed(:read_ai_catalog_flow)
          expect_allowed(:create_ai_catalog_third_party_flow_item_consumer)
          expect_allowed(:read_ai_catalog_third_party_flow)
          expect_allowed(:create_ai_catalog_agent_item_consumer)
          expect_allowed(:create_ai_catalog_skill_item_consumer)
        end
      end

      context 'when catalog is not available for user' do
        it 'disables the catalog permissions' do
          expect_disallowed(:admin_ai_catalog_item_consumer)
          expect_disallowed(:read_ai_catalog_item_consumer)
          expect_disallowed(:create_ai_catalog_flow_item_consumer)
          expect_disallowed(:read_ai_catalog_flow)
          expect_disallowed(:create_ai_catalog_third_party_flow_item_consumer)
          expect_disallowed(:read_ai_catalog_third_party_flow)
          expect_disallowed(:create_ai_catalog_agent_item_consumer)
          expect_disallowed(:create_ai_catalog_skill_item_consumer)
        end
      end
    end
  end

  describe 'provision_ai_catalog ability' do
    let(:ai_catalog_available) { true }
    let(:current_user) { maintainer }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?)
        .with(group, :ai_catalog).and_return(ai_catalog_available)
    end

    context 'when anonymous' do
      let(:current_user) { anonymous }

      it { expect_disallowed(:provision_ai_catalog) }
    end

    context 'when duo_features_enabled is false and not locked (off by default)' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: false)
      end

      it { expect_allowed(:provision_ai_catalog) }
    end

    context 'when duo_features_enabled is locked to false (never on)' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: true)
      end

      where(role: %i[maintainer owner])

      with_them do
        let(:current_user) { public_send(role) }

        it { expect_disallowed(:provision_ai_catalog) }
      end
    end

    context 'when namespace_settings is nil' do
      before do
        allow(group).to receive(:namespace_settings).and_return(nil)
      end

      it { expect_allowed(:provision_ai_catalog) }
    end
  end

  describe 'create_ai_catalog_item_consumer ability' do
    let(:ai_catalog_available) { true }
    let(:current_user) { maintainer }

    before do
      allow(::Gitlab::Llm::StageCheck).to receive(:available?)
        .with(group, :ai_catalog).and_return(ai_catalog_available)
    end

    context 'when anonymous' do
      let(:current_user) { anonymous }

      it { expect_disallowed(:create_ai_catalog_item_consumer) }
    end

    context 'when duo_features_enabled is false and not locked (off by default)' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: false)
      end

      it { expect_allowed(:create_ai_catalog_item_consumer) }
    end

    context 'when duo_features_enabled is locked to false (never on)' do
      before do
        group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: true)
      end

      where(role: %i[maintainer owner])

      with_them do
        let(:current_user) { public_send(role) }

        it { expect_disallowed(:create_ai_catalog_item_consumer) }
      end
    end

    context 'when namespace_settings is nil' do
      before do
        allow(group).to receive(:namespace_settings).and_return(nil)
      end

      it { expect_allowed(:create_ai_catalog_item_consumer) }
    end
  end

  secrets_manager_write_permissions = %i[
    create_secret
    update_secret
    delete_secret
    provision_secrets_manager
    deprovision_secrets_manager
    update_secrets_permission
    delete_secrets_permission
  ].freeze

  # Reads that surface the Secrets Manager status/entitlement so the UI can render
  # the current state (and upgrade/trial CTA). These stay available regardless of
  # entitlement; only secret-data reads and writes are entitlement-gated.
  secrets_manager_surface_permissions = %i[
    read_group_secrets_manager_status
    read_secrets_manager
  ].freeze

  # Mints a JWT for reading straight from OpenBao (the non-CI/CD REST access-token
  # endpoint). Follows the stricter CI-pipeline carve-out (grace only), not the
  # broader Web/GraphQL one.
  secrets_manager_direct_read_permissions = %i[
    create_secrets_manager_api_jwt
  ].freeze

  # Deletes stay allowed in read-only entitlement states (`blocked`) so users
  # can still remove the secrets they can see. Permission management does not.
  secrets_manager_delete_permissions = %i[
    delete_secret
  ].freeze

  shared_examples 'handling secrets manager permission' do
    # The condition delegates to Availability.for_group? (licensed? && enabled).
    # enabled_for_group? combinations are covered in availability_spec.rb; here we
    # stub it plus the license and assert the policy reacts to both dimensions.
    context 'when SM availability is satisfied' do
      before do
        stub_licensed_features(native_secrets_management: true)
        allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(group).and_return(true)
      end

      # Baseline role tests under a paid entitlement; each entitlement state is
      # exercised below.
      context 'when the entitlement permits access' do
        before do
          stub_secrets_manager_entitlement
        end

        it 'allows or disallows the permission based on role' do
          if allowed
            expect_allowed(permission)
          else
            expect_disallowed(permission)
          end
        end

        context 'when the native_secrets_management license is not available' do
          before do
            stub_licensed_features(native_secrets_management: false)
          end

          it { expect_disallowed(permission) }
        end
      end

      [
        [:ineligible, nil],
        [:blocked, :trial_expired],
        [:blocked, :credits_exhausted],
        [:blocked, :on_demand_disabled],
        [:blocked, :grace],
        [:blocked, :subscription_grace_period_expired],
        [:trial_eligible, nil],
        [:trial, nil],
        [:paid, nil],
        [:offline_paid, nil]
      ].each do |state, blocked_reason|
        label = blocked_reason ? "#{state} (#{blocked_reason})" : state.to_s

        context "when the entitlement state is #{label}" do
          before do
            entitlement = ::SecretsManagement::Entitlement.new(state: state, blocked_reason: blocked_reason)
            allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
          end

          it 'enforces the entitlement on top of the role' do
            surface_permission = secrets_manager_surface_permissions.include?(permission)
            write_permission = secrets_manager_write_permissions.include?(permission)
            delete_permission = secrets_manager_delete_permissions.include?(permission)
            direct_read_permission = secrets_manager_direct_read_permissions.include?(permission)
            entitlement_permits =
              if surface_permission
                true
              elsif direct_read_permission
                state != :ineligible && (state != :blocked || blocked_reason == :grace)
              else
                case state
                when :ineligible then false
                # Both are read-only for a root group, and deletes follow reads.
                when :trial_eligible, :blocked then !write_permission || delete_permission
                else true
                end
              end

            if allowed && entitlement_permits
              expect_allowed(permission)
            else
              expect_disallowed(permission)
            end
          end
        end
      end
    end

    context 'when SM availability is not satisfied' do
      before do
        stub_licensed_features(native_secrets_management: true)
        allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(group).and_return(false)
      end

      it 'disallows the permission' do
        expect_disallowed(permission)
      end
    end
  end

  describe 'provision_secrets_manager' do
    let(:permission) { :provision_secrets_manager }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  describe 'deprovision_secrets_manager' do
    let(:permission) { :deprovision_secrets_manager }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  describe 'delete_secrets_permission' do
    let(:permission) { :delete_secrets_permission }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  describe 'update_secrets_permission' do
    let(:permission) { :update_secrets_permission }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  describe 'read_secrets_manager' do
    let(:permission) { :read_secrets_manager }

    where(:current_user, :allowed) do
      ref(:maintainer) | true
      ref(:owner)      | true
      ref(:admin)      | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  describe 'read_group_secrets_manager_status' do
    let(:permission) { :read_group_secrets_manager_status }

    where(:current_user, :allowed) do
      ref(:reporter) | true
      ref(:owner)    | true
      ref(:admin)    | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  describe 'read_secrets_permission' do
    let(:permission) { :read_secrets_permission }

    where(:current_user, :allowed) do
      ref(:maintainer) | true
      ref(:owner)      | true
      ref(:admin)      | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager permission'
    end
  end

  %i[read_secret create_secret update_secret delete_secret create_secrets_manager_api_jwt].each do |permission|
    describe permission.to_s do
      let(:permission) { permission }

      where(:group_visibility, :current_user, :allowed) do
        :private  | ref(:owner)      | true
        :private  | ref(:reporter)   | true
        :private  | ref(:admin)      | false
        :public   | ref(:reporter)   | true
        :public   | ref(:guest)      | false
      end

      with_them do
        before do
          group.update!(visibility_level: Gitlab::VisibilityLevel.string_options[group_visibility])
        end

        it_behaves_like 'handling secrets manager permission'
      end
    end
  end

  describe 'trial_eligible entitlement on a subgroup' do
    subject { described_class.new(owner, subgroup) }

    before do
      stub_licensed_features(native_secrets_management: true)
      allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(subgroup).and_return(true)
      entitlement = ::SecretsManagement::Entitlement.new(state: :trial_eligible)
      allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
    end

    %i[read_secret read_secrets_manager read_secrets_permission read_group_secrets_manager_status].each do |permission|
      it "disallows #{permission}" do
        expect_disallowed(permission)
      end
    end

    it 'disallows delete_secret along with reads' do
      expect_disallowed(:delete_secret)
    end

    it 'disallows the direct-read JWT (REST access-token endpoint)' do
      expect_disallowed(:create_secrets_manager_api_jwt)
    end

    # The policy reads the beta cohort off the resolved entitlement
    # (`beta_window_eligible`), which the resolver derives per realm, so the
    # same rules cover SaaS namespace enrollment and self-managed instance
    # enrollment.
    context 'when the root group is in the beta cohort' do
      before do
        entitlement = ::SecretsManagement::Entitlement.new(state: :trial_eligible, beta_window_eligible: true)
        allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
      end

      %i[read_secret read_secrets_manager read_secrets_permission read_group_secrets_manager_status]
        .each do |permission|
        it "allows #{permission}" do
          expect_allowed(permission)
        end
      end

      it 'keeps writes until the beta program ends' do
        expect_allowed(:create_secret, :update_secret, :delete_secret)
      end

      context 'when the beta program has ended' do
        before do
          entitlement = ::SecretsManagement::Entitlement.new(
            state: :trial_eligible, beta_window_eligible: true, beta_program_ended: true
          )
          allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
        end

        it 'keeps read visibility' do
          expect_allowed(:read_secret, :read_secrets_manager, :read_group_secrets_manager_status)
        end

        it 'denies creates and updates' do
          expect_disallowed(:create_secret, :update_secret)
        end

        it 'keeps deletes so the cohort can clean up its secrets' do
          expect_allowed(:delete_secret)
        end

        it 'still denies the direct-read JWT' do
          expect_disallowed(:create_secrets_manager_api_jwt)
        end
      end

      context 'when the entitlement resolves to ineligible during the beta window' do
        before do
          entitlement = ::SecretsManagement::Entitlement.new(state: :ineligible, beta_window_eligible: true)
          allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
        end

        it 'keeps reads and writes' do
          expect_allowed(:read_secret, :create_secret, :update_secret, :delete_secret)
        end

        context 'when the beta program has ended' do
          before do
            entitlement = ::SecretsManagement::Entitlement.new(
              state: :ineligible, beta_window_eligible: true, beta_program_ended: true
            )
            allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
          end

          it 'denies reads and deletes alike (nothing is visible to clean up)' do
            expect_disallowed(:read_secret, :delete_secret)
          end
        end
      end
    end

    context 'when the entitlement is explicitly not beta-window eligible' do
      before do
        entitlement = ::SecretsManagement::Entitlement.new(state: :trial_eligible, beta_window_eligible: false)
        allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
      end

      it 'disallows reads' do
        expect_disallowed(:read_secret)
      end
    end
  end

  describe 'secrets manager entitlement lookups for a non-member' do
    let_it_be(:public_group) { create(:group, :public) }
    let_it_be(:public_subgroup) { create(:group, :public, parent: public_group) }

    before do
      stub_licensed_features(native_secrets_management: true)
      allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).and_return(true)
      stub_secrets_manager_entitlement(state: :ineligible)
    end

    # The entitlement conditions call CustomersDot, so their manual score keeps
    # them behind the role checks a non-member already fails. The subgroup
    # covers `secrets_manager_entitlement_trial_eligible_on_non_root_group`.
    %i[public_group public_subgroup].each do |namespace|
      context "on #{namespace}" do
        subject { described_class.new(non_group_member, public_send(namespace)) }

        it 'denies Secrets Manager abilities without resolving the entitlement', :aggregate_failures do
          expect_disallowed(
            :read_group_secrets_manager_status, :read_secrets_manager, :read_secret, :create_secret,
            :update_secret, :delete_secret, :read_secrets_permission, :update_secrets_permission,
            :delete_secrets_permission, :provision_secrets_manager, :deprovision_secrets_manager,
            :create_secrets_manager_api_jwt
          )
          expect(::SecretsManagement::Entitlement).not_to have_received(:for)
        end
      end
    end
  end

  describe 'trial_eligible entitlement after the beta cutoff' do
    subject { described_class.new(owner, group) }

    before do
      stub_licensed_features(native_secrets_management: true)
      allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(group).and_return(true)
      entitlement = ::SecretsManagement::Entitlement.new(state: :trial_eligible, beta_program_ended: true)
      allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
    end

    it 'disallows the direct-read JWT (REST access-token endpoint)' do
      expect_disallowed(:create_secrets_manager_api_jwt)
    end

    it 'still allows Rails-brokered reads' do
      expect_allowed(:read_secret)
    end
  end

  # Policy conditions deliberately do not emit denial telemetry: they are pure
  # predicates re-run on speculative `can?` checks and GraphQL type
  # authorization. Emission happens at the entry points instead (GraphQL write
  # concern, CI runner payload gate, service gate).
  describe 'secrets manager entitlement denial telemetry' do
    let(:policy) { described_class.new(owner, group) }
    let(:entitlement) { ::SecretsManagement::Entitlement.new(state: :blocked, blocked_reason: :trial_expired) }

    before do
      stub_licensed_features(native_secrets_management: true)
      allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(group).and_return(true)
      allow(::SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
    end

    it 'does not emit denial telemetry from policy conditions' do
      expect(::SecretsManagement::Entitlement::DenialTelemetry).not_to receive(:track)

      policy.allowed?(:create_secret)
      policy.allowed?(:read_secret)
    end
  end

  shared_examples 'handling secrets manager enrollment permission' do
    # Group-level enrollment is SaaS-only and requires the license.
    context 'when on GitLab.com', :saas do
      before do
        stub_licensed_features(native_secrets_management: true)
      end

      if params[:allowed]
        it { expect_allowed(permission) }
      else
        it { expect_disallowed(permission) }
      end

      context 'when the license is not available' do
        before do
          stub_licensed_features(native_secrets_management: false)
        end

        it 'disallows the permission' do
          expect_disallowed(permission)
        end
      end

      context 'when the group is a non-root subgroup' do
        let(:subgroup) { create(:group, :private, parent: group) }
        let(:subgroup_policy) { described_class.new(current_user, subgroup) }

        it 'disallows the permission on the subgroup' do
          expect(subgroup_policy.allowed?(permission)).to be(false)
        end
      end
    end

    context 'when not on GitLab.com' do
      it 'disallows the permission (group-level enrollment is SaaS-only)' do
        expect_disallowed(permission)
      end
    end
  end

  describe 'create_secrets_manager_enrollment' do
    let(:permission) { :create_secrets_manager_enrollment }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager enrollment permission'
    end
  end

  describe 'enable_secrets_manager_add_on' do
    let(:permission) { :enable_secrets_manager_add_on }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager enrollment permission'
    end
  end

  describe 'start_secrets_manager_trial' do
    let(:permission) { :start_secrets_manager_trial }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager enrollment permission'
    end
  end

  describe 'delete_secrets_manager_enrollment' do
    let(:permission) { :delete_secrets_manager_enrollment }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager enrollment permission'
    end
  end

  describe 'read_secrets_manager_enrollment' do
    let(:permission) { :read_secrets_manager_enrollment }

    where(:current_user, :allowed) do
      ref(:owner) | true
      ref(:admin) | true
    end

    with_them :enable_admin_mode do
      it_behaves_like 'handling secrets manager enrollment permission'
    end
  end

  # Independent of availability and entitlement: an Owner must still reach the
  # settings when a trial has lapsed or the entitlement is blocked.
  describe 'read_secrets_manager_settings' do
    let(:permission) { :read_secrets_manager_settings }
    let(:secrets_manager_status) { :active }

    before do
      create(:group_secrets_manager, secrets_manager_status, group: group) if secrets_manager_status
    end

    where(:current_user, :allowed) do
      ref(:owner)            | true
      ref(:maintainer)       | false
      ref(:developer)        | false
      ref(:security_manager) | false
      ref(:reporter)         | false
      ref(:planner)          | false
      ref(:guest)            | false
      ref(:non_group_member) | false
      ref(:anonymous)        | false
    end

    with_them do
      it { allowed ? expect_allowed(permission) : expect_disallowed(permission) }
    end

    context 'when user is owner' do
      let(:current_user) { owner }

      context 'when secrets manager is not available for the group' do
        before do
          allow(::SecretsManagement::Availability).to receive(:for_group?).with(group).and_return(false)
        end

        it { expect_allowed(permission) }
      end

      # :ineligible fires the broadest entitlement prevent list (denies even reads).
      context 'when the entitlement denies access' do
        before do
          allow(::SecretsManagement::Availability).to receive(:for_group?).with(group).and_return(true)
          stub_secrets_manager_entitlement(state: :ineligible)
        end

        it { expect_allowed(permission) }
      end

      context 'when the secrets manager is not active' do
        let(:secrets_manager_status) { :provisioning }

        it { expect_disallowed(permission) }
      end

      context 'when the group has no secrets manager' do
        let(:secrets_manager_status) { nil }

        it { expect_disallowed(permission) }
      end
    end
  end

  describe 'read_secrets_manager_entitlement' do
    let(:permission) { :read_secrets_manager_entitlement }

    before do
      stub_licensed_features(native_secrets_management: true)
    end

    context 'when Secrets Manager is available for the group' do
      before do
        allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(group).and_return(true)
      end

      context 'when admin mode is disabled' do
        let(:current_user) { admin }

        it { expect_disallowed(permission) }
      end

      context 'with the entitlement state' do
        where(:state, :current_user, :allowed) do
          :trial      | ref(:reporter)   | true
          :trial      | ref(:guest)      | false
          :ineligible | ref(:reporter)   | false
          :ineligible | ref(:maintainer) | true
        end

        with_them do
          before do
            stub_secrets_manager_entitlement(state: state)
          end

          if params[:allowed]
            it { expect_allowed(permission) }
          else
            it { expect_disallowed(permission) }
          end
        end
      end

      context 'when a Guest is checked' do
        let(:current_user) { guest }

        it 'does not resolve the entitlement' do
          expect(::SecretsManagement::Entitlement).not_to receive(:for)

          expect_disallowed(permission)
        end
      end

      context 'on a subgroup while the top-level group is TRIAL_ELIGIBLE' do
        let_it_be(:subgroup) { create(:group, :private, parent: group) }

        subject { described_class.new(current_user, subgroup) }

        before do
          allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).and_return(true)
          allow(::SecretsManagement::Entitlement).to receive(:for).and_return(
            ::SecretsManagement::Entitlement.new(state: :trial_eligible, beta_window_eligible: beta_window_eligible)
          )
        end

        where(:beta_window_eligible, :current_user, :allowed) do
          false | ref(:reporter)   | false
          false | ref(:maintainer) | true
          true  | ref(:reporter)   | true
        end

        with_them do
          if params[:allowed]
            it { expect_allowed(permission) }
          else
            it { expect_disallowed(permission) }
          end
        end
      end
    end

    context 'when Secrets Manager is not enabled for the group, for example after an opt-out' do
      before do
        allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).with(group).and_return(false)
      end

      context 'when the group can re-enroll', :saas do
        where(:current_user, :allowed) do
          ref(:maintainer)       | false
          ref(:owner)            | true
          ref(:admin)            | true
        end

        with_them :enable_admin_mode do
          if params[:allowed]
            it { expect_allowed(permission) }
          else
            it { expect_disallowed(permission) }
          end
        end
      end

      context 'when the group cannot re-enroll' do
        where(:current_user) { [ref(:maintainer), ref(:owner), ref(:admin)] }

        with_them :enable_admin_mode do
          it { expect_disallowed(permission) }
        end
      end
    end

    context 'when the native_secrets_management license is not available' do
      before do
        stub_licensed_features(native_secrets_management: false)
      end

      where(:current_user) { [ref(:maintainer), ref(:owner), ref(:admin)] }

      with_them :enable_admin_mode do
        it { expect_disallowed(permission) }
      end
    end
  end

  # See ee/spec/support/shared_examples/policies/secrets_manager_ui_abilities_shared_examples.rb
  # for the expected matrix.
  describe 'Secrets Manager UI abilities matrix' do
    include_context 'with secrets manager UI abilities matrix setup'

    # `can_start_trial` and `can_enable_add_on` on a group page. Both are billing
    # actions on the top-level group's subscription: SaaS Owners keep them in
    # every entitlement state (the mutation decides eligibility), self-managed
    # never grants them at group level because the instance admin owns billing.
    %i[start_secrets_manager_trial enable_secrets_manager_add_on].each do |group_ability|
      describe group_ability.to_s do
        let(:ability) { group_ability }

        context 'when the group is top-level' do
          let(:policy) { described_class.new(current_user, group) }

          include_context 'with secrets manager allowed roles (owner and up)'

          with_them :enable_admin_mode do
            it_behaves_like 'secrets manager ability kept by allowed roles per realm only in',
              saas: SecretsManagerUiAbilities::EVERY_STATE,
              self_managed: SecretsManagerUiAbilities::NO_STATE
          end

          # Self-managed denies these for every role, so the negative cases only
          # mean something on SaaS.
          context 'when on GitLab.com', :saas do
            it_behaves_like 'secrets manager ability disallowed when admin mode is off'
            it_behaves_like 'secrets manager ability disallowed without the license'

            # Billing CTAs must stay reachable after an Owner opts out, otherwise
            # there is no way back in.
            context 'when SM availability is not satisfied' do
              let(:current_user) { owner }

              before do
                allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).and_return(false)
                stub_secrets_manager_entitlement(state: :trial_eligible)
              end

              it { expect(policy.allowed?(ability)).to be(true) }
            end
          end
        end

        context 'when the group is a subgroup' do
          let(:policy) { described_class.new(current_user, subgroup) }

          include_context 'with secrets manager allowed roles (owner and up)'

          with_them :enable_admin_mode do
            it_behaves_like 'secrets manager ability kept by allowed roles per realm only in',
              saas: SecretsManagerUiAbilities::NO_STATE,
              self_managed: SecretsManagerUiAbilities::NO_STATE
          end
        end
      end
    end

    describe 'provision_secrets_manager' do
      let(:ability) { :provision_secrets_manager }

      context 'when the group is top-level' do
        let(:policy) { described_class.new(current_user, group) }

        it_behaves_like 'secrets manager provisioning ability'

        context 'when SM availability is not satisfied' do
          let(:current_user) { owner }

          before do
            allow(::SecretsManagement::Availability).to receive(:enabled_for_group?).and_return(false)
            stub_secrets_manager_entitlement(state: :paid)
          end

          it { expect(policy.allowed?(ability)).to be(false) }
        end
      end

      context 'when the group is a subgroup' do
        let(:policy) { described_class.new(current_user, subgroup) }

        it_behaves_like 'secrets manager provisioning ability'
      end
    end

    describe 'create_secret' do
      let(:ability) { :create_secret }
      let(:policy) { described_class.new(current_user, group) }

      it_behaves_like 'secrets manager secret-creation ability'
    end
  end

  describe 'read_workforce_sync_defect' do
    using RSpec::Parameterized::TableSyntax

    let(:current_user) { owner }

    where(:saas, :licensed, :feature_flag, :allowed) do
      true  | true  | true  | true
      false | true  | true  | false
      true  | false | true  | false
      true  | true  | false | false
    end

    with_them do
      before do
        stub_saas_features(workforce_hierarchies: saas)
        stub_licensed_features(workforce_hierarchies: licensed)
        stub_feature_flags(workday_integration: feature_flag)
      end

      it { expect(described_class.new(current_user, group).allowed?(:read_workforce_sync_defect)).to be(allowed) }
    end

    context 'when the group is a subgroup' do
      before do
        stub_saas_features(workforce_hierarchies: true)
        stub_licensed_features(workforce_hierarchies: true)
      end

      it { expect(described_class.new(current_user, subgroup).allowed?(:read_workforce_sync_defect)).to be(false) }
    end

    context 'with a custom role that can manage integrations' do
      let_it_be(:current_user) { create(:user) }
      let_it_be(:member_role) { create(:member_role, :guest, namespace: group, admin_integrations: true) }

      before_all do
        create(:group_member, :guest, group: group, user: current_user, member_role: member_role)
      end

      before do
        stub_saas_features(workforce_hierarchies: true)
        stub_licensed_features(custom_roles: true, workforce_hierarchies: true)
      end

      it { expect(described_class.new(current_user, group).allowed?(:read_workforce_sync_defect)).to be(true) }
    end
  end

  shared_examples 'a permission that needs the Workday integration to be available' do
    let(:current_user) { owner }

    before do
      stub_licensed_features(workforce_hierarchies: true)
      stub_saas_features(workforce_hierarchies: true)
    end

    it { expect_allowed(permission) }

    context 'when not on GitLab.com' do
      before do
        stub_saas_features(workforce_hierarchies: false)
      end

      it { expect_disallowed(permission) }
    end

    context 'when workforce hierarchies are not licensed' do
      before do
        stub_licensed_features(workforce_hierarchies: false)
      end

      it { expect_disallowed(permission) }
    end

    context 'when the Workday integration feature flag is disabled' do
      before do
        stub_feature_flags(workday_integration: false)
      end

      it { expect_disallowed(permission) }
    end

    context 'when the group is a subgroup' do
      subject { described_class.new(current_user, subgroup) }

      it { expect_disallowed(permission) }
    end

    context 'with a custom role that can manage integrations' do
      let_it_be(:current_user) { create(:user) }
      let_it_be(:member_role) { create(:member_role, :guest, namespace: group, admin_integrations: true) }

      before_all do
        create(:group_member, :guest, group: group, user: current_user, member_role: member_role)
      end

      before do
        stub_licensed_features(custom_roles: true, workforce_hierarchies: true)
      end

      it { expect_allowed(permission) }
    end
  end

  describe 'read_workforce_sync' do
    let(:permission) { :read_workforce_sync }

    it_behaves_like 'a permission that needs the Workday integration to be available'
  end

  describe 'create_workforce_sync' do
    let(:permission) { :create_workforce_sync }

    it_behaves_like 'a permission that needs the Workday integration to be available'

    context 'when the group is archived' do
      let_it_be(:archived_group) { create(:group, :archived, owners: owner) }

      subject { described_class.new(owner, archived_group) }

      before do
        stub_licensed_features(workforce_hierarchies: true)
        stub_saas_features(workforce_hierarchies: true)
      end

      it { expect_disallowed(permission) }
    end
  end

  describe 'auditors' do
    let_it_be(:group) { create(:group, :private) }
    let(:user) { auditor }

    subject { described_class.new(user, group) }

    before do
      create_current_license_without_expiration(plan: License::ULTIMATE_PLAN)
    end

    context 'for read_* permissions' do
      let(:excluded_permissions) do
        [
          :read_advanced_dependency_management,
          :read_ai_foundational_flow,
          :read_ai_catalog_mcp_server,
          :read_ai_catalog_flow,
          :read_ai_catalog_item,
          :read_ai_catalog_third_party_flow,
          :read_ai_catalog_item_consumer,
          :read_ai_catalog_item_consumer_variable,
          :read_ai_flow_trigger,
          :read_ai_tool_rule,
          :read_avatar,
          :read_badge,
          :read_ci_cd_analytics,
          :read_govern_policy,
          :read_ci_namespace_settings,
          :read_code,
          :read_composer_package,
          :read_confidential_epic,
          :read_counts,
          :read_crm_contact,
          :read_crm_organization,
          :read_custom_attribute,
          :read_customizable_dashboards,
          :read_dedicated_hosted_runner_usage,
          :read_dependency_proxy_setting,
          :read_deploy_token,
          :read_descendant_group,
          :read_design_activity,
          :read_enterprise_ai_analytics,
          :read_epic_award_emoji,
          :read_epic_discussion,
          :read_epic_discussion_note,
          :read_epic_iid,
          :read_epic_issue,
          :read_epic_label_event,
          :read_epic_link,
          :read_epic_link_relation,
          :read_epic_note,
          :read_epic_note_award_emoji,
          :read_epic_relation,
          :read_epic_state_event,
          :read_event,
          :read_feature_catalog_explore_page,
          :read_group_activity_analytics,
          :read_group_analytics_dashboards,
          :read_group_coverage_reports,
          :read_group_credentials_inventory,
          :read_two_factor_member,
          :read_group_member_invite,
          :read_group_saml_identity,
          :read_group_scim_identity,
          :read_group_secrets_manager_status,
          :read_secrets_manager,
          :read_secrets_manager_enrollment,
          :read_secrets_manager_entitlement,
          :read_secrets_permission,
          :read_harbor_registry,
          :read_integration,
          :read_internal_note,
          :read_issue_statistic,
          :read_jobs_statistics,
          :read_ldap_group_link,
          :read_limit_alert,
          :read_markdown_upload,
          :read_member,
          :read_member_access_request,
          :read_member_approval,
          :read_member_role,
          :read_model_selection_allowlist,
          :read_merge_request,
          :read_milestone_issue,
          :read_milestone_merge_request,
          :read_namespace_cluster_agent_mapping,
          :read_namespace_via_membership,
          :read_note,
          :read_npm_package_tag,
          :read_oauth_application,
          :read_observability_portal,
          :read_orbit_setting,
          :read_orbit_trial,
          :read_package,
          :read_pro_ai_analytics,
          :read_project,
          :read_prometheus,
          :read_push_rule,
          :read_pypi_package,
          :read_release,
          :read_resource_access_token,
          :read_runner_cloud_provisioning_info,
          :read_runner_gke_provisioning_info,
          :read_runner_usage,
          :read_runners_registration_token,
          :read_saml_sso_setting,
          :read_saved_reply,
          :read_secret,
          :read_secrets_manager_settings,
          :read_security_attribute,
          :read_security_configuration,
          :read_security_inventory,
          :read_security_orchestration_policy_project,
          :read_service_account,
          :read_service_account_personal_access_token,
          :read_shared_project,
          :read_statistics,
          :read_subgroup,
          :read_subgroup_epic,
          :read_subscription_usage,
          :read_timelog_category,
          :read_usage_quotas,
          :read_wiki_page_meta_note,
          :read_work_item_agent_plan,
          :read_work_item_decision,
          :read_work_item_setting,
          :read_workforce_hierarchy,
          :read_workforce_sync,
          :read_workforce_sync_defect,
          :read_virtual_registry,
          :read_virtual_registry_cleanup_policy,
          :read_virtual_registry_setting
        ]
      end

      let(:read_permissions) { described_class.ability_map.map.keys.select { |k| k.to_s.start_with?('read_') } }
      let(:expected_permissions) { read_permissions - excluded_permissions }

      it 'allows the permission', :aggregate_failures do
        expect_allowed(*expected_permissions)
      end
    end
  end

  describe 'subgroup/project-provisioned service account restrictions' do
    let_it_be(:service_account) { create(:user, :service_account, owner_of: group) }

    subject { described_class.new(service_account, group) }

    before do
      stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true)
    end

    it_behaves_like 'subgroup/project-provisioned service account restriction', :create_service_account
  end

  describe 'update_subscription_usage_cap in an Organization-billed Organization', :saas_gitlab_com_subscriptions do
    let_it_be(:billed_organization) { create(:organization) }
    let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
    let_it_be(:sibling_group) { create(:group, organization: billed_organization) }
    let_it_be(:unbilled_group) { create(:group, organization: create(:organization)) }
    let_it_be(:group_owner) { create(:user, owner_of: [nominated_group, sibling_group, unbilled_group]) }
    let_it_be(:gitlab_subscription) { create(:gitlab_subscription, :ultimate, namespace: nominated_group) }

    let(:current_user) { group_owner }

    before_all do
      create(:organization_gitlab_subscription, organization: billed_organization,
        gitlab_subscription: gitlab_subscription)
    end

    before do
      stub_ee_application_setting(should_check_namespace_plan: true)
    end

    subject { described_class.new(current_user, target_group) }

    where(:target_group) { [ref(:nominated_group), ref(:sibling_group)] }

    with_them do
      it { expect_disallowed(:update_subscription_usage_cap) }

      context 'when organization_billing is disabled' do
        before do
          stub_feature_flags(organization_billing: false)
        end

        it { expect_allowed(:update_subscription_usage_cap) }
      end

      context 'when the user is an admin', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_allowed(:update_subscription_usage_cap) }
      end
    end

    context 'when the Organization has no billing namespace' do
      let(:target_group) { unbilled_group }

      it { expect_allowed(:update_subscription_usage_cap) }
    end

    context 'when the nominated group is not entitled to GitLab Credits' do
      let_it_be(:free_organization) { create(:organization) }
      let_it_be(:free_group) { create(:group, organization: free_organization, owners: group_owner) }

      let(:target_group) { free_group }

      before_all do
        create(:organization_gitlab_subscription, organization: free_organization,
          gitlab_subscription: create(:gitlab_subscription, :free, namespace: free_group))
      end

      it { expect_allowed(:update_subscription_usage_cap) }
    end
  end
end
