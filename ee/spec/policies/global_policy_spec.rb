# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GlobalPolicy, :aggregate_failures, feature_category: :shared do
  include AdminModeHelper
  include ExternalAuthorizationServiceHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:admin) { create(:admin) }
  let_it_be_with_reload(:current_user) { create(:user) }
  let_it_be(:user) { create(:user) }
  let_it_be(:security_policy_bot) { create(:user, :security_policy_bot) }

  subject { described_class.new(current_user, [user]) }

  describe 'reading operations dashboard' do
    context 'when licensed' do
      before do
        stub_licensed_features(operations_dashboard: true)
      end

      it { expect_allowed(:read_operations_dashboard) }

      context 'and the user is not logged in' do
        let(:current_user) { nil }

        it { expect_disallowed(:read_operations_dashboard) }
      end
    end

    context 'when unlicensed' do
      before do
        stub_licensed_features(operations_dashboard: false)
      end

      it { expect_disallowed(:read_operations_dashboard) }
    end
  end

  describe 'access_workspaces_feature ability' do
    where(:anonymous, :licensed, :allowed) do
      # anonymous  | licensed  | allowed
      true         | true      | false
      false        | false     | false
      true         | false     | false
      false        | true      | true
    end

    with_them do
      let(:current_user) { anonymous ? nil : user }

      before do
        stub_licensed_features(remote_development: licensed)
      end

      it 'matches expected permission' do
        if allowed
          expect_allowed(:access_workspaces_feature)
        else
          expect_disallowed(:access_workspaces_feature)
        end
      end
    end

    context 'when anon=false and licensed=true it is allowed' do
      # TODO: This is a redundant test because the TableSyntax test above was giving false positives.
      #       See https://gitlab.com/gitlab-org/gitlab/-/merge_requests/136642#note_1670763898

      let(:current_user) { user }

      before do
        stub_licensed_features(remote_development: true)
      end

      it { expect_allowed(:access_workspaces_feature) }
    end
  end

  context 'when admin mode enabled', :enable_admin_mode do
    let(:current_user) { admin }

    it 'allows admin abilities' do
      expect_allowed(
        :read_licenses, :delete_license, :read_all_geo, :read_all_workspaces, :update_gitlab_subscription,
        :read_cloud_connector_status, :read_admin_subscription, :read_ldap_admin_role_link,
        :create_ldap_admin_role_link, :delete_ldap_admin_role_link, :update_subscription_usage_cap,
        :read_subscription_usage, :force_hard_delete_ai_catalog_item, :clear_active_context_dead_queue,
        :replay_active_context_dead_queue, :create_add_on_assignment, :delete_add_on_assignment, :read_add_on_purchase,
        :read_license, :read_member_approval
      )
    end
  end

  context 'when admin mode disabled' do
    let(:current_user) { admin }

    it 'disallows admin abilities' do
      expect_disallowed(
        :read_licenses, :delete_license, :read_all_geo, :read_all_workspaces, :update_gitlab_subscription,
        :read_cloud_connector_status, :read_admin_subscription, :read_admin_data_management, :read_ldap_admin_role_link,
        :create_ldap_admin_role_link, :delete_ldap_admin_role_link, :update_subscription_usage_cap,
        :read_subscription_usage, :force_hard_delete_ai_catalog_item, :clear_active_context_dead_queue,
        :replay_active_context_dead_queue, :create_add_on_assignment, :delete_add_on_assignment, :read_add_on_purchase,
        :read_license, :read_member_approval
      )
    end
  end

  it { expect_disallowed(:force_hard_delete_ai_catalog_item) }
  it { expect_disallowed(:clear_active_context_dead_queue) }
  it { expect_disallowed(:replay_active_context_dead_queue) }

  describe 'enable_secrets_manager_add_on' do
    let(:ability) { :enable_secrets_manager_add_on }

    before do
      allow(::License).to receive(:feature_available?).and_call_original
      allow(::License).to receive(:feature_available?).with(:native_secrets_management).and_return(true)
    end

    context 'when admin mode is enabled', :enable_admin_mode do
      let(:current_user) { admin }

      it { expect_allowed(ability) }

      context 'when on GitLab.com', :saas do
        it 'is disallowed (the instance add-on is self-managed only)' do
          expect_disallowed(ability)
        end
      end

      context 'when license is not available' do
        before do
          allow(::License).to receive(:feature_available?).with(:native_secrets_management).and_return(false)
        end

        it { expect_disallowed(ability) }
      end
    end

    context 'when admin mode is disabled' do
      let(:current_user) { admin }

      it { expect_disallowed(ability) }
    end

    context 'when current user is not an admin' do
      it { expect_disallowed(ability) }
    end
  end

  describe 'Secrets Manager instance enrollment permissions' do
    let(:abilities) do
      [:create_secrets_manager_enrollment, :delete_secrets_manager_enrollment, :read_secrets_manager_enrollment]
    end

    before do
      allow(::License).to receive(:feature_available?).and_call_original
      allow(::License).to receive(:feature_available?).with(:native_secrets_management).and_return(true)
    end

    context 'when admin mode is enabled', :enable_admin_mode do
      let(:current_user) { admin }

      it 'allows all enrollment abilities' do
        expect_allowed(*abilities)
      end

      context 'when on GitLab.com', :saas do
        it 'disallows all enrollment abilities (instance enrollment is self-managed only)' do
          expect_disallowed(*abilities)
        end
      end

      context 'when license is not available' do
        before do
          allow(::License).to receive(:feature_available?).with(:native_secrets_management).and_return(false)
        end

        it 'disallows all enrollment abilities' do
          expect_disallowed(*abilities)
        end
      end
    end

    context 'when admin mode is disabled' do
      let(:current_user) { admin }

      it 'disallows all enrollment abilities' do
        expect_disallowed(*abilities)
      end
    end

    context 'when current user is not an admin' do
      it 'disallows all enrollment abilities' do
        abilities.each { |ability| expect_disallowed(ability) }
      end
    end
  end

  describe 'Secrets Manager instance trial and entitlement permissions' do
    let(:abilities) do
      [:start_secrets_manager_trial, :read_secrets_manager_entitlement]
    end

    before do
      allow(::License).to receive(:feature_available?).and_call_original
      allow(::License).to receive(:feature_available?).with(:native_secrets_management).and_return(true)
    end

    context 'when admin mode is enabled', :enable_admin_mode do
      let(:current_user) { admin }

      it 'allows the instance trial and entitlement abilities' do
        expect_allowed(*abilities)
      end

      context 'when on GitLab.com', :saas do
        it 'disallows the abilities (the instance trial is self-managed only)' do
          expect_disallowed(*abilities)
        end
      end

      context 'when license is not available' do
        before do
          allow(::License).to receive(:feature_available?).with(:native_secrets_management).and_return(false)
        end

        it 'disallows the abilities' do
          expect_disallowed(*abilities)
        end
      end
    end

    context 'when admin mode is disabled' do
      let(:current_user) { admin }

      it 'disallows the abilities' do
        expect_disallowed(*abilities)
      end
    end

    context 'when current user is not an admin' do
      it 'disallows the abilities' do
        abilities.each { |ability| expect_disallowed(ability) }
      end
    end
  end

  # See ee/spec/support/shared_examples/policies/secrets_manager_ui_abilities_shared_examples.rb
  # for the expected matrix.
  describe 'Secrets Manager UI abilities matrix' do
    include_context 'with secrets manager UI abilities matrix setup'

    let_it_be(:anonymous) { nil }
    let_it_be(:auditor) { create(:user, :auditor) }

    # The self-managed counterparts of the group billing abilities are admin-only
    # and never apply on SaaS, where billing is per top-level group.
    %i[start_secrets_manager_trial enable_secrets_manager_add_on].each do |instance_ability|
      describe instance_ability.to_s do
        let(:ability) { instance_ability }
        let(:policy) { described_class.new(current_user, :global) }

        where(:current_user, :role_allows) do
          ref(:anonymous) | false
          ref(:user)      | false
          ref(:auditor)   | false
          ref(:admin)     | true
        end

        with_them :enable_admin_mode do
          it_behaves_like 'secrets manager ability kept by allowed roles per realm only in',
            saas: SecretsManagerUiAbilities::NO_STATE,
            self_managed: SecretsManagerUiAbilities::EVERY_STATE
        end

        it_behaves_like 'secrets manager ability disallowed when admin mode is off'

        context 'when the license is not available', :enable_admin_mode do
          let(:current_user) { admin }

          before do
            stub_licensed_features(native_secrets_management: false)
            stub_secrets_manager_entitlement(state: :trial_eligible)
          end

          it { expect(policy.allowed?(ability)).to be(false) }
        end
      end
    end
  end

  describe ':report_ai_catalog_item' do
    context 'when user is logged in and abuse notification email is present' do
      before do
        stub_application_setting(abuse_notification_email: 'abuse@example.com')
      end

      it { expect_allowed(:report_ai_catalog_item) }
    end

    context 'when user is logged in but abuse notification email is not configured' do
      before do
        stub_application_setting(abuse_notification_email: '')
      end

      it { expect_disallowed(:report_ai_catalog_item) }
    end

    context 'when user is anonymous' do
      let(:current_user) { nil }

      before do
        stub_application_setting(abuse_notification_email: 'abuse@example.com')
      end

      it { expect_disallowed(:report_ai_catalog_item) }
    end
  end

  shared_examples 'analytics policy' do |action|
    context 'anonymous user' do
      let(:current_user) { nil }

      it 'is not allowed' do
        expect_disallowed(action)
      end
    end

    context 'authenticated user' do
      it 'is allowed' do
        expect_allowed(action)
      end
    end
  end

  describe 'view_productivity_analytics' do
    include_examples 'analytics policy', :view_productivity_analytics
  end

  describe 'update_max_pages_size' do
    context 'when feature is enabled' do
      before do
        stub_licensed_features(pages_size_limit: true)
      end

      it { expect_disallowed(:update_max_pages_size) }

      context 'when admin mode enabled', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_allowed(:update_max_pages_size) }
      end

      context 'when admin mode disabled' do
        let(:current_user) { admin }

        it { expect_disallowed(:update_max_pages_size) }
      end
    end

    context 'when user is an admin' do
      let(:current_user) { admin }

      it { expect_disallowed(:update_max_pages_size) }
    end
  end

  describe 'update_compute_minutes_quota' do
    it { expect_disallowed(:update_compute_minutes_quota) }

    context 'for an admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect_allowed(:update_compute_minutes_quota) }
      end

      context 'when admin mode is disabled' do
        it { expect_disallowed(:update_compute_minutes_quota) }
      end
    end
  end

  describe 'create_group_with_default_branch_protection' do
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

          it { expect_allowed(:create_group_with_default_branch_protection) }
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(:create_group_with_default_branch_protection) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(:create_group_with_default_branch_protection) }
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

          it { expect_allowed(:create_group_with_default_branch_protection) }
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          it { expect_allowed(:create_group_with_default_branch_protection) }
        end
      end
    end

    context 'for a normal user' do
      context 'when the `default_branch_protection_restriction_in_groups` feature is available' do
        before do
          stub_licensed_features(default_branch_protection_restriction_in_groups: true)
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is enabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: true)
          end

          it { expect_allowed(:create_group_with_default_branch_protection) }
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          it { expect_disallowed(:create_group_with_default_branch_protection) }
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

          it { expect_allowed(:create_group_with_default_branch_protection) }
        end

        context 'when the setting `group_owners_can_manage_default_branch_protection` is disabled' do
          before do
            stub_ee_application_setting(group_owners_can_manage_default_branch_protection: false)
          end

          it { expect_allowed(:create_group_with_default_branch_protection) }
        end
      end
    end
  end

  describe 'custom roles' do
    describe 'various permissions' do
      where(:permission, :license) do
        :admin_member_role | :custom_roles
        :view_member_roles | :custom_roles
        :view_member_roles | :default_roles_assignees
        :read_admin_role   | :custom_roles
        :create_admin_role | :custom_roles
      end

      include_examples 'permission allowed for admins with the license'
    end

    describe 'read_member_role' do
      let(:permissions) { [:read_member_role] }

      context 'when custom_roles feature is enabled' do
        before do
          stub_licensed_features(custom_roles: true)
        end

        context 'for anynomous user' do
          let(:current_user) { nil }

          it { expect_disallowed(*permissions) }
        end

        context 'for registered user' do
          let(:current_user) { user }

          it { expect_allowed(*permissions) }
        end
      end

      context 'when custom_roles feature is disabled' do
        context 'when admin mode enabled', :enable_admin_mode do
          let(:current_user) { admin }

          it { expect_disallowed(*permissions) }
        end
      end
    end
  end

  describe ':export_user_permissions', :enable_admin_mode do
    let(:policy) { :export_user_permissions }

    let_it_be(:admin) { build_stubbed(:admin) }
    let_it_be(:guest) { build_stubbed(:user) }

    where(:role, :licensed, :allowed) do
      :admin | true | true
      :admin | false | false
      :guest | true | false
      :guest | false | false
    end

    with_them do
      let(:current_user) { public_send(role) }

      before do
        stub_licensed_features(export_user_permissions: licensed)
      end

      it 'matches expected permission' do
        if allowed
          expect_allowed(policy)
        else
          expect_disallowed(policy)
        end
      end
    end
  end

  describe 'create_group_via_api' do
    let(:policy) { :create_group_via_api }

    context 'when on .com', :saas do
      before do
        stub_ee_application_setting(top_level_group_creation_enabled: false)
      end

      context 'when user is an admin', :do_not_mock_admin_mode_setting do
        let(:current_user) { admin }

        it { expect_allowed(policy) }

        context 'when in admin_mode', :enable_admin_mode do
          it { expect_allowed(policy) }
        end
      end

      context 'when user is a non-admin user' do
        let(:current_user) { user }

        it { expect_disallowed(policy) }
      end
    end

    context 'when on self-managed' do
      context 'when the top_level_group_creation_enabled application_setting is enabled (default)' do
        context 'when user is an admin', :do_not_mock_admin_mode_setting do
          let(:current_user) { admin }

          it { expect_allowed(policy) }

          context 'when in admin_mode', :enable_admin_mode do
            it { expect_allowed(policy) }
          end
        end

        context 'when user is a non-admin user' do
          let(:current_user) { user }

          it { expect_allowed(policy) }
        end
      end

      context 'when the top_level_group_creation_enabled application_setting is disabled' do
        before do
          stub_ee_application_setting(top_level_group_creation_enabled: false)
        end

        context 'when user is an admin', :enable_admin_mode do
          let(:current_user) { admin }

          it { expect_disallowed(policy) }
        end

        context 'when user is a non-admin user' do
          let(:current_user) { user }

          it { expect_disallowed(policy) }
        end
      end
    end
  end

  describe ':view_instance_devops_adoption and the DevOps adoption namespace permissions', :enable_admin_mode do
    let(:current_user) { admin }
    let(:devops_adoption_permissions) do
      %i[view_instance_devops_adoption create_devops_adoption_namespace delete_devops_adoption]
    end

    context 'when license does not include the feature' do
      before do
        stub_licensed_features(instance_level_devops_adoption: false)
      end

      it { expect_disallowed(*devops_adoption_permissions) }
    end

    context 'when feature is enabled and license include the feature' do
      before do
        stub_licensed_features(instance_level_devops_adoption: true)
      end

      it { expect_allowed(*devops_adoption_permissions) }

      context 'for non-admins' do
        let(:current_user) { user }

        it { expect_disallowed(*devops_adoption_permissions) }
      end
    end

    context 'when feature is enabled through usage ping features' do
      before do
        stub_usage_ping_features(true)
      end

      it { expect_allowed(*devops_adoption_permissions) }

      context 'for non-admins' do
        let(:current_user) { user }

        it { expect_disallowed(*devops_adoption_permissions) }
      end
    end
  end

  describe 'read_runner_usage' do
    include AdminModeHelper

    where(:licensed, :is_admin, :enable_admin_mode, :clickhouse_configured, :expected) do
      true  | true  | true  | true  | true
      false | true  | true  | true  | false
      true  | false | true  | true  | false
      true  | true  | false | true  | false
      true  | true  | true  | false | false
    end

    with_them do
      before do
        stub_licensed_features(runner_performance_insights: licensed)

        enable_admin_mode!(admin) if enable_admin_mode

        allow(::Gitlab::ClickHouse).to receive(:configured?).and_return(clickhouse_configured)
      end

      let(:current_user) { is_admin ? admin : user }

      it 'matches expectation' do
        if expected
          expect_allowed(:read_runner_usage)
        else
          expect_disallowed(:read_runner_usage)
        end
      end
    end
  end

  describe 'read_jobs_statistics' do
    context 'when feature is enabled' do
      before do
        stub_licensed_features(runner_performance_insights: true)
      end

      it { expect_disallowed(:read_jobs_statistics) }

      context 'when admin mode enabled', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_allowed(:read_jobs_statistics) }
      end

      context 'when admin mode disabled' do
        let(:current_user) { admin }

        it { expect_disallowed(:read_jobs_statistics) }
      end
    end

    context 'when feature is disabled' do
      before do
        stub_licensed_features(runner_performance_insights: false)
      end

      context 'when admin mode enabled', :enable_admin_mode do
        let(:current_user) { admin }

        it { expect_disallowed(:read_jobs_statistics) }
      end
    end
  end

  describe 'read_namespace_duo_availability' do
    it { expect_disallowed(:read_namespace_duo_availability) }

    context 'when admin mode enabled', :enable_admin_mode do
      let(:current_user) { admin }

      it { expect_allowed(:read_namespace_duo_availability) }
    end

    context 'when admin mode disabled' do
      let(:current_user) { admin }

      it { expect_disallowed(:read_namespace_duo_availability) }
    end

    context 'when the user is an auditor' do
      let(:current_user) { create(:user, :auditor) }

      it { expect_disallowed(:read_namespace_duo_availability) }
    end
  end

  describe 'read_duo_setting' do
    it { expect_disallowed(:read_duo_setting) }

    context 'when admin mode enabled', :enable_admin_mode do
      let(:current_user) { admin }

      it { expect_allowed(:read_duo_setting) }
    end

    context 'when admin mode disabled' do
      let(:current_user) { admin }

      it { expect_disallowed(:read_duo_setting) }
    end
  end

  describe 'read_user_access_level' do
    let_it_be(:auditor) { create(:user, :auditor) }
    let_it_be(:organization_admin) { create(:organization_owner).user }

    let(:instance_admin) { admin }

    where(:current_user, :admin_mode, :allowed) do
      ref(:instance_admin)     | true  | true
      ref(:instance_admin)     | false | false
      ref(:auditor)            | false | true
      ref(:organization_admin) | false | false
      ref(:user)               | false | false
      nil                      | false | false
    end

    with_them do
      before do
        enable_admin_mode!(current_user) if admin_mode
      end

      if params[:allowed]
        it { expect_allowed(:read_user_access_level) }
      else
        it { expect_disallowed(:read_user_access_level) }
      end
    end
  end

  describe 'read runner upgrade status' do
    where(:license_available?, :paid_namespace?, :allowed?) do
      true  | true  | true
      true  | false | true
      false | true  | true
      false | false | false
    end

    with_them do
      before do
        stub_licensed_features(runner_upgrade_management: license_available?)
        allow(current_user).to receive(:belongs_to_paid_namespace?).and_return(paid_namespace?)
      end

      it 'matches expected permission' do
        if allowed?
          expect_allowed(:read_runner_upgrade_status)
        else
          expect_disallowed(:read_runner_upgrade_status)
        end
      end
    end
  end

  %i[
    create_audit_event_streaming_destination
    read_audit_event_streaming_destination
    update_audit_event_streaming_destination
    delete_audit_event_streaming_destination
  ].each do |ability|
    describe ability.to_s do
      shared_examples 'admin external events is not allowed' do
        context 'when user is instance admin' do
          context 'when admin mode enabled', :enable_admin_mode do
            subject { described_class.new(admin, nil) }

            it { expect_disallowed(ability) }
          end

          context 'when admin mode disabled' do
            subject { described_class.new(admin, nil) }

            it { expect_disallowed(ability) }
          end
        end

        context 'when user is not instance admin' do
          subject { described_class.new(user, nil) }

          it { expect_disallowed(ability) }
        end
      end

      context 'when licence is enabled' do
        before do
          stub_licensed_features(external_audit_events: true)
        end

        context 'when user is instance admin' do
          context 'when admin mode enabled', :enable_admin_mode do
            subject { described_class.new(admin, nil) }

            it { expect_allowed(ability) }
          end

          context 'when admin mode disabled' do
            subject { described_class.new(admin, nil) }

            it { expect_disallowed(ability) }
          end
        end

        context 'when user is not instance admin' do
          subject { described_class.new(user, nil) }

          it { expect_disallowed(ability) }
        end
      end

      context 'when licence is not enabled' do
        it_behaves_like 'admin external events is not allowed'
      end
    end
  end

  describe 'access_code_suggestions' do
    let(:policy) { :access_code_suggestions }

    where(:code_suggestions_licensed, :duo_pro_seat_assigned, :lock_duo_features_enabled,
      :code_suggestions_enabled_for_user) do
      true  | true  | false  | true
      true  | false | false  | false
      true  | false | true   | false
      true  | true  | true   | false
      false | true  | false  | false
      false | false | false  | false
      false | true  | true   | false
      false | false | true   | false
    end

    with_them do
      before do
        stub_licensed_features(code_suggestions: code_suggestions_licensed)
        stub_application_setting(
          duo_features_enabled: !lock_duo_features_enabled,
          lock_duo_features_enabled: lock_duo_features_enabled
        )

        # This is needed to allow responding differently based on the arguments. We make the default throw an error
        # to check we don't get unexpected calls.
        # See https://rspec.info/features/3-12/rspec-mocks/setting-constraints/matching-arguments/
        allow(current_user).to receive(:allowed_to_use?).and_raise(StandardError)

        allow(current_user).to receive(:allowed_to_use?).with(:code_suggestions).and_return(duo_pro_seat_assigned)
      end

      it 'matches expected permission' do
        if code_suggestions_enabled_for_user
          expect_allowed(:access_code_suggestions)
        else
          expect_disallowed(:access_code_suggestions)
        end
      end
    end

    context 'when an active SM gitlab_credits add-on exists (free-tier self-managed)' do
      before do
        stub_licensed_features(code_suggestions: false)
        stub_application_setting(lock_duo_features_enabled: false)
        allow(::GitlabSubscriptions::Duo).to receive(:active_self_managed_gitlab_credits?).and_return(true)
        allow(current_user).to receive(:allowed_to_use?).with(:code_suggestions).and_return(true)
      end

      it { expect_allowed(:access_code_suggestions) }
    end

    context 'when Code Suggestions is turned off for the instance' do
      before do
        stub_licensed_features(code_suggestions: true)
        stub_application_setting(duo_code_suggestions_enabled: false)
        allow(current_user).to receive(:allowed_to_use?).with(:code_suggestions).and_return(true)
      end

      it { expect_disallowed(:access_code_suggestions) }
    end
  end

  describe 'access_duo_classic_chat' do
    let(:policy) { :access_duo_classic_chat }

    context 'when on .org or .com', :saas do
      where(:duo_pro_seat_assigned, :duo_chat_enabled_for_user) do
        true  | true
        false | false
      end

      with_them do
        before do
          allow(current_user).to receive(:allowed_to_use?).with(:chat,
            unit_primitive_name: :duo_classic_chat).and_return(duo_pro_seat_assigned)
        end

        it 'matches expected permission' do
          if duo_chat_enabled_for_user
            expect_allowed(policy)
          else
            expect_disallowed(policy)
          end
        end
      end
    end

    context 'when not on .org or .com' do
      where(:lock_duo_features_enabled, :duo_pro_seat_assigned, :duo_chat_enabled_for_user) do
        true  | true  | false
        true  | false | false
        false | false | false
        false | true  | true
      end

      with_them do
        before do
          allow(::Gitlab).to receive(:org_or_com?).and_return(false)
          stub_ee_application_setting(
            duo_features_enabled: !lock_duo_features_enabled,
            lock_duo_features_enabled: lock_duo_features_enabled
          )
          allow(current_user).to receive(:allowed_to_use?).with(:chat,
            unit_primitive_name: :duo_classic_chat).and_return(duo_pro_seat_assigned)
        end

        it 'matches expected permission' do
          if duo_chat_enabled_for_user
            expect_allowed(policy)
          else
            expect_disallowed(policy)
          end
        end
      end
    end

    context 'when amazon q is connected' do
      where(:duo_chat_on_saas, :amazon_q_connected, :duo_chat_enabled_for_user) do
        true  | true  | true
        false | true  | true
        true  | false | false
        true  | false | false
      end

      with_them do
        before do
          allow(::Gitlab).to receive(:com?).and_return(duo_chat_on_saas)
          allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_connected)
          stub_licensed_features(ai_chat: true, amazon_q: true)
        end

        it 'matches expected permission' do
          if duo_chat_enabled_for_user
            expect_allowed(policy)
          else
            expect_disallowed(policy)
          end
        end
      end
    end
  end

  describe 'access_duo_agentic_chat' do
    let(:policy) { :access_duo_agentic_chat }

    context 'when on .org or .com', :saas do
      where(:duo_agentic_chat_enabled_for_user, :allowed) do
        true  | true
        false | false
      end

      with_them do
        before do
          allow(current_user).to receive(:allowed_to_use?).with(:agentic_chat, unit_primitive_name: :duo_chat)
            .and_return(duo_agentic_chat_enabled_for_user)
        end

        it 'matches expected permission' do
          if allowed
            expect_allowed(policy)
          else
            expect_disallowed(policy)
          end
        end
      end

      context 'when user is nil' do
        let(:current_user) { nil }

        it { expect_disallowed(policy) }
      end
    end

    context 'when not on .org or .com' do
      where(:lock_duo_features_enabled, :duo_agentic_chat_enabled_for_user, :allowed) do
        true  | true  | false
        true  | false | false
        false | false | false
        false | true  | true
      end

      with_them do
        before do
          allow(::Gitlab).to receive(:org_or_com?).and_return(false)
          stub_ee_application_setting(
            duo_features_enabled: !lock_duo_features_enabled,
            lock_duo_features_enabled: lock_duo_features_enabled
          )
          allow(current_user).to receive(:allowed_to_use?).with(:agentic_chat, unit_primitive_name: :duo_chat)
            .and_return(duo_agentic_chat_enabled_for_user)
        end

        it 'matches expected permission' do
          if allowed
            expect_allowed(policy)
          else
            expect_disallowed(policy)
          end
        end
      end
    end
  end

  describe 'access_duo_entry_point' do
    where(:has_classic_chat, :has_agentic_chat, :allowed) do
      true  | true  | true
      true  | false | true
      false | true  | true
      false | false | false
    end

    with_them do
      before do
        allow(current_user).to receive(:allowed_to_use?)
          .with(:chat, unit_primitive_name: :duo_classic_chat).and_return(has_classic_chat)
        allow(current_user).to receive(:allowed_to_use?)
          .with(:agentic_chat, unit_primitive_name: :duo_chat).and_return(has_agentic_chat)
      end

      it 'matches expected permission' do
        if allowed
          expect_allowed(:access_duo_entry_point)
        else
          expect_disallowed(:access_duo_entry_point)
        end
      end
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      it { expect_disallowed(:access_duo_entry_point) }
    end
  end

  describe 'read_ai_catalog' do
    before do
      allow(Ai::Catalog).to receive(:available_for_user?).and_return(ai_catalog_available)
    end

    context 'when AI Catalog is available for the instance' do
      let(:ai_catalog_available) { true }

      it { expect_allowed(:read_ai_catalog) }
    end

    context 'when AI Catalog is not available for the instance' do
      let(:ai_catalog_available) { false }

      it { expect_disallowed(:read_ai_catalog) }
    end
  end

  describe 'read_ai_catalog_flow' do
    before do
      allow(Ai::Catalog).to receive(:available_for_user?).and_return(ai_catalog_available)
    end

    context 'when AI Catalog is available' do
      let(:ai_catalog_available) { true }

      it { expect_allowed(:read_ai_catalog_flow) }
    end

    context 'when AI Catalog is not available' do
      let(:ai_catalog_available) { false }

      it { expect_disallowed(:read_ai_catalog_flow) }
    end
  end

  describe 'git access' do
    context 'security policy bot' do
      let(:current_user) { security_policy_bot }

      it { expect_allowed(:access_git) }
    end
  end

  describe 'api access' do
    context 'security policy bot' do
      let(:current_user) { security_policy_bot }

      it { expect_allowed(:access_api) }
      it { expect_allowed(:execute_graphql_mutation) }
    end
  end

  describe 'explain git commands' do
    let(:policy) { :access_glab_ask_git_command }

    where(:lock_duo_features_enabled, :allowed_to_use, :enabled_for_user) do
      false | false | false
      true  | true  | false
      false | true  | true
    end

    with_them do
      before do
        stub_application_setting(
          duo_features_enabled: !lock_duo_features_enabled,
          lock_duo_features_enabled: lock_duo_features_enabled
        )

        allow(current_user).to receive(:allowed_to_use?)
          .with(:glab_ask_git_command, licensed_feature: :glab_ask_git_command).and_return(allowed_to_use)
      end

      it 'matches expected permission' do
        if enabled_for_user
          expect_allowed(policy)
        else
          expect_disallowed(policy)
        end
      end
    end

    context 'when user is nil' do
      let(:current_user) { nil }

      it { expect_disallowed(policy) }
    end
  end

  describe 'read_enterprise_ai_analytics' do
    context "when regular user" do
      let(:current_user) { build(:user) }

      it { expect_disallowed(:read_enterprise_ai_analytics) }
    end

    context 'when admin', :enable_admin_mode do
      let(:current_user) { admin }

      it { expect_allowed(:read_enterprise_ai_analytics) }
    end
  end

  describe 'manage instance AI model configuration' do
    let(:current_user) { admin }

    shared_context 'with expected license and active add-on' do
      before do
        stub_licensed_features(self_hosted_models: true)
        allow(::GitlabSubscriptions::AddOnPurchase)
          .to receive_message_chain(:for_self_managed, :for_duo_core_pro_or_enterprise, :active, :exists?)
          .and_return(true)
        allow(::GitlabSubscriptions::AddOnPurchase)
          .to receive_message_chain(:for_self_managed, :for_self_hosted_dap, :active, :exists?)
          .and_return(false)
      end
    end

    describe "manage self-hosted AI models" do
      using RSpec::Parameterized::TableSyntax

      context "when regular user" do
        let(:current_user) { build(:user) }

        include_context 'with expected license and active add-on'

        it 'does not grant the granular self-hosted model permissions' do
          expect_disallowed(
            :read_ai_self_hosted_model, :create_ai_self_hosted_model, :update_ai_self_hosted_model,
            :delete_ai_self_hosted_model, :check_ai_self_hosted_model_connection, :read_ai_feature_setting,
            :update_ai_feature_setting, :read_ai_self_hosted_model_setting, :update_ai_self_hosted_model_setting,
            :create_functional_verification_workflow, :read_functional_verification_check
          )
        end
      end

      context 'when admin', :enable_admin_mode do
        where(
          :is_licensed, :is_active_duo_add_on, :is_active_dap_add_on, :is_duo_enterprise, :is_saas,
          :dedicated_instance, :allow_dedicated_self_hosted, :amazon_q_enabled, :is_offline_license,
          :self_hosted_allowed
        ) do
          # Both add-on types available
          true  | true  | true  | true  | false | false | false | false | false | true
          # Only Duo Core/Pro/Enterprise add-on
          true  | true  | false | true  | false | false | false | false | false | true
          # Only DAP add-on with offline license
          true  | false | true  | false | false | false | false | false | true  | true
          # Only DAP add-on with online license (dap_self_hosted? returns true for online)
          true  | false | true  | false | false | false | false | false | false | true
          # Amazon Q enabled
          true  | true  | false | false | false | false | false | true  | false | false
          # Is SaaS
          true  | true  | true  | true  | true  | false | false | false | false | false
          # Dedicated instance
          true  | true  | false | true  | false | true  | false | false | false | false
          # Allowed dedicated instance
          true  | true  | false | true  | false | true  | true  | false | false | true
          # No license
          false | true  | false | true  | false | false | false | false | false | false
        end

        with_them do
          let(:license_double) do
            instance_double(License, offline_cloud_license?: is_offline_license)
          end

          before do
            stub_licensed_features(self_hosted_models: is_licensed)
            allow(License).to receive(:current).and_return(license_double)
            allow(::GitlabSubscriptions::AddOnPurchase)
              .to receive_message_chain(:for_self_managed, :for_duo_core_pro_or_enterprise, :active, :exists?)
              .and_return(is_active_duo_add_on)
            allow(::GitlabSubscriptions::AddOnPurchase)
              .to receive_message_chain(:for_self_managed, :for_self_hosted_dap, :active, :exists?)
              .and_return(is_active_dap_add_on)
            allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_enabled)
            allow(::GitlabSubscriptions::AddOnPurchase)
              .to receive_message_chain(:for_self_managed, :for_duo_enterprise, :active, :exists?)
              .and_return(is_duo_enterprise)

            stub_saas_features(gitlab_com_subscriptions: is_saas)

            allow(Gitlab::CurrentSettings).to receive(:gitlab_dedicated_instance?).and_return(dedicated_instance)
            stub_env('ALLOW_DEDICATED_SELF_HOSTED_AIGW', allow_dedicated_self_hosted.to_s)
          end

          it 'grants the granular self-hosted model permissions when self-hosted models are allowed' do
            policy = described_class.new(current_user, [user])

            %i[
              read_ai_self_hosted_model create_ai_self_hosted_model update_ai_self_hosted_model
              delete_ai_self_hosted_model check_ai_self_hosted_model_connection
              read_ai_self_hosted_model_setting update_ai_self_hosted_model_setting
              create_functional_verification_workflow read_functional_verification_check
            ].each do |permission|
              expect(policy.allowed?(permission)).to eq(self_hosted_allowed),
                "expected #{permission} to be #{self_hosted_allowed}"
            end
          end

          it 'grants the AI feature setting permissions with either self-hosted models or instance model selection',
            :aggregate_failures do
            policy = described_class.new(current_user, [user])
            expected = self_hosted_allowed || policy.allowed?(:update_model_selection)

            expect(policy.allowed?(:read_ai_feature_setting)).to eq(expected)
            expect(policy.allowed?(:update_ai_feature_setting)).to eq(expected)
          end
        end
      end
    end

    describe "read_model_selection and update_model_selection" do
      using RSpec::Parameterized::TableSyntax

      context "when regular user" do
        let(:current_user) { build(:user) }

        include_context 'with expected license and active add-on'

        it { expect_disallowed(:read_model_selection, :update_model_selection) }
      end

      context 'when admin', :enable_admin_mode do
        where(
          :amazon_q_enabled, :is_licensed, :is_offline_license, :model_selection_allowed
        ) do
          # Online license with license
          false | true  | false | true
          # Amazon Q connected
          true  | true  | false | false
          # Offline license (blocks instance_model_selection_available)
          false | true  | true  | false
          # No license
          false | false | false | false
        end
        with_them do
          let(:license_double) do
            instance_double(License, offline_cloud_license?: is_offline_license)
          end

          before do
            stub_licensed_features(self_hosted_models: is_licensed)
            allow(License).to receive(:current).and_return(license_double)
            allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_enabled)
          end

          it 'matches expected permission' do
            if model_selection_allowed
              expect_allowed(:read_model_selection, :update_model_selection)
            else
              expect_disallowed(:read_model_selection, :update_model_selection)
            end
          end

          it 'grants the AI feature setting permissions with either instance model selection or self-hosted models',
            :aggregate_failures do
            policy = described_class.new(current_user, [user])
            expected = policy.allowed?(:update_model_selection) ||
              policy.allowed?(:read_ai_self_hosted_model)

            expect(policy.allowed?(:read_ai_feature_setting)).to eq(expected)
            expect(policy.allowed?(:update_ai_feature_setting)).to eq(expected)
          end
        end
      end
    end

    describe "model selection allowlist" do
      using RSpec::Parameterized::TableSyntax

      context "when regular user" do
        let(:current_user) { build(:user) }

        it { expect_disallowed(:read_model_selection_allowlist, :update_model_selection_allowlist) }
      end

      context 'when admin', :enable_admin_mode do
        where(:online_cloud_license, :allowlist_accessible) do
          true  | true
          false | false
        end

        with_them do
          let(:license_double) do
            instance_double(License, online_cloud_license?: online_cloud_license)
          end

          before do
            allow(License).to receive(:current).and_return(license_double)
          end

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

    describe "manage self-hosted DAP models" do
      using RSpec::Parameterized::TableSyntax

      context "when regular user" do
        let(:current_user) { build(:user) }

        it { expect_disallowed(:read_dap_self_hosted_model) }
        it { expect_disallowed(:update_dap_self_hosted_model) }
      end

      context 'when admin', :enable_admin_mode do # -- Table syntax requires long lines for readability
        where(
          :is_offline_license, :is_dap_add_on_available, :can_read_dap_models, :can_update_dap_models
        ) do
          # Online license (always allowed regardless of add-on)
          false | true  | true  | true
          # Online license without DAP add-on (still allowed)
          false | false | true  | true
          # Offline cloud license with DAP add-on
          true  | true  | true  | true
          # Offline cloud license without DAP add-on
          true  | false | false | false
        end
        with_them do
          let(:license_double) do
            instance_double(License, offline_cloud_license?: is_offline_license)
          end

          before do
            allow(License).to receive(:current).and_return(license_double)
            allow(::GitlabSubscriptions::AddOnPurchase)
              .to receive_message_chain(:for_self_managed, :for_self_hosted_dap, :active, :exists?)
              .and_return(is_dap_add_on_available)
          end

          it 'matches expected read permission' do
            if can_read_dap_models
              expect_allowed(:read_dap_self_hosted_model)
            else
              expect_disallowed(:read_dap_self_hosted_model)
            end
          end

          it 'matches expected update permission' do
            if can_update_dap_models
              expect_allowed(:update_dap_self_hosted_model)
            else
              expect_disallowed(:update_dap_self_hosted_model)
            end
          end
        end
      end
    end
  end

  context 'custom permissions', :enable_admin_mode do
    let_it_be(:enabled_for_all) { %i[access_admin_area read_application_statistics] }

    where(:custom_ability, :enabled_permissions) do
      :read_admin_cicd         | %i[read_admin_cicd]
      :read_admin_subscription | %i[read_admin_subscription read_billable_member read_license read_licenses]
      :read_admin_users        | %i[read_admin_users read_user_access_level]
      :read_admin_groups       | %i[read_admin_groups]
      :read_admin_projects     | %i[read_admin_projects]
    end

    with_them do
      context 'when a user is assigned an admin custom role' do
        before do
          create(:admin_member_role, custom_ability, user: current_user)
        end

        context 'when custom_roles feature is enabled' do
          before do
            stub_licensed_features(custom_roles: true)
          end

          it { expect_allowed(*(enabled_permissions + enabled_for_all)) }
        end

        context 'when custom_roles feature is disabled' do
          before do
            stub_licensed_features(custom_roles: false)
          end

          it { expect_disallowed(*(enabled_permissions + enabled_for_all)) }
        end
      end
    end

    context 'with read_admin_monitoring custom role' do
      before_all do
        create(:admin_member_role, :read_admin_monitoring, user: current_user)
      end

      def base_permissions
        %i[read_admin_background_migrations
          read_admin_gitaly_servers
          read_admin_health_check
          read_admin_system_information
          access_admin_area
          read_application_statistics]
      end

      def permissions_with_data_management
        base_permissions.insert(1, :read_admin_data_management)
      end

      where(:custom_roles_enabled, :data_management_enabled, :geo_enabled, :allowed, :permissions) do
        true  | true  | true  | true  | permissions_with_data_management
        true  | true  | false | true  | base_permissions
        true  | false | false | true  | base_permissions
        false | true  | true  | false | base_permissions
        false | true  | false | false | base_permissions
        false | false | false | false | base_permissions
      end

      with_them do
        before do
          allow(::Gitlab::Geo).to receive(:enabled?).and_return(geo_enabled)
          stub_licensed_features(data_management: data_management_enabled, custom_roles: custom_roles_enabled)
        end

        it 'matches expected permission' do
          if allowed
            expect_allowed(*permissions)
          else
            expect_disallowed(*permissions)
          end
        end
      end
    end
  end

  describe 'manage duo core features' do
    let_it_be(:license) { create(:license, plan: License::ULTIMATE_PLAN) }
    let(:current_user) { admin }

    context 'when Duo Core features are not available', :enable_admin_mode do
      before do
        stub_licensed_features(code_suggestions: false, ai_chat: false)
      end

      it { expect_disallowed(:update_duo_core_setting) }
    end

    context 'when Duo Core features are available' do
      context 'when user is not an admin' do
        let(:current_user) { user }

        it { expect_disallowed(:update_duo_core_setting) }
      end

      context 'with admin mode disabled' do
        it { expect_disallowed(:update_duo_core_setting) }
      end

      context 'with admin mode enabled', :enable_admin_mode do
        it { expect_allowed(:update_duo_core_setting) }
      end
    end
  end

  describe 'update AI Gateway timeout' do
    let(:current_user) { admin }

    context 'when user is not an admin' do
      let(:current_user) { user }

      it { expect_disallowed(:update_ai_gateway_timeout) }
    end

    context 'with admin mode disabled' do
      it { expect_disallowed(:update_ai_gateway_timeout) }
    end

    context 'with admin mode enabled', :enable_admin_mode do
      it { expect_allowed(:update_ai_gateway_timeout) }

      context 'when Duo Core features are not available' do
        before do
          stub_licensed_features(code_suggestions: false, ai_chat: false)
        end

        it { expect_allowed(:update_ai_gateway_timeout) }
      end

      context 'on a Dedicated instance' do
        before do
          allow(Gitlab::CurrentSettings).to receive(:gitlab_dedicated_instance?).and_return(true)
        end

        it { expect_allowed(:update_ai_gateway_timeout) }
      end
    end
  end

  describe 'manage third party agents access' do
    using RSpec::Parameterized::TableSyntax

    describe ':create_third_party_agent_direct_access_token permission' do
      where(:direct_access_setting_disabled, :user_allowed, :allowed) do
        false | true  | true
        false | false | false
        true  | true  | false
        true  | false | false
      end

      with_them do
        before do
          stub_application_setting(disabled_direct_code_suggestions: direct_access_setting_disabled)
          allow(current_user).to receive(:allowed_to_use?).with(
            :duo_agent_platform, unit_primitive_name: :ai_gateway_model_provider_proxy
          ).and_return(user_allowed)
        end

        it 'matches expected permission' do
          if allowed
            expect_allowed(:create_third_party_agent_direct_access_token)
          else
            expect_disallowed(:create_third_party_agent_direct_access_token)
          end
        end
      end

      context 'when user has no paid add-on but has credits with DAP enabled' do
        before do
          stub_application_setting(disabled_direct_code_suggestions: false)
          allow(current_user).to receive(:allowed_to_use?).with(
            :duo_agent_platform, unit_primitive_name: :ai_gateway_model_provider_proxy
          ).and_return(false)
          create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: nil)
          Ai::Setting.for_organization(current_user.organization).update!(duo_agent_platform_enabled: true)
        end

        it { expect_allowed(:create_third_party_agent_direct_access_token) }
      end

      context 'when user is anonymous' do
        let(:current_user) { nil }

        it { expect_disallowed(:create_third_party_agent_direct_access_token) }
      end
    end
  end

  describe 'data management' do
    let(:current_user) { admin }

    where(:admin_mode, :data_management_available, :geo_enabled, :allowed) do
      true  | true  | true  | true
      true  | true  | false | false
      true  | false | true  | false
      true  | false | false | false
      false | true  | true  | false
      false | true  | false | false
      false | false | true  | false
      false | false | false | false
    end

    with_them do
      before do
        enable_admin_mode!(current_user) if admin_mode
        allow(::Gitlab::Geo).to receive(:enabled?).and_return(geo_enabled)
        stub_licensed_features(data_management: data_management_available)
      end

      it 'matches expected permission' do
        if allowed
          expect_allowed(:read_admin_data_management)
        else
          expect_disallowed(:read_admin_data_management)
        end
      end
    end
  end

  describe 'read_knowledge_graph_setting' do
    let(:current_user) { admin }

    where(:admin_mode, :saas, :orbit_licensed, :allowed) do
      true  | false | true  | true
      true  | true  | true  | false
      true  | false | false | true
      false | false | true  | false
    end

    with_them do
      before do
        enable_admin_mode!(current_user) if admin_mode
        stub_saas_features(gitlab_com_subscriptions: saas)
        stub_licensed_features(orbit: orbit_licensed)
        stub_config(knowledge_graph: { 'enabled' => true })
      end

      if params[:allowed]
        it { expect_allowed(:read_knowledge_graph_setting) }
      else
        it { expect_disallowed(:read_knowledge_graph_setting) }
      end
    end

    context 'when user is non-admin' do
      let(:current_user) { user }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_licensed_features(orbit: true)
        stub_config(knowledge_graph: { 'enabled' => true })
      end

      it { expect_disallowed(:read_knowledge_graph_setting) }
    end
  end

  describe 'update_knowledge_graph_setting' do
    let(:current_user) { admin }

    where(:admin_mode, :saas, :orbit_licensed, :allowed) do
      true  | false | true  | true
      true  | true  | true  | false
      true  | false | false | false
      false | false | true  | false
    end

    with_them do
      before do
        enable_admin_mode!(current_user) if admin_mode
        stub_saas_features(gitlab_com_subscriptions: saas)
        stub_licensed_features(orbit: orbit_licensed)
        stub_config(knowledge_graph: { 'enabled' => true })
      end

      if params[:allowed]
        it { expect_allowed(:update_knowledge_graph_setting) }
      else
        it { expect_disallowed(:update_knowledge_graph_setting) }
      end
    end

    context 'when user is non-admin' do
      let(:current_user) { user }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_licensed_features(orbit: true)
        stub_config(knowledge_graph: { 'enabled' => true })
      end

      it { expect_disallowed(:update_knowledge_graph_setting) }
    end
  end

  describe 'start_orbit_trial' do
    let(:current_user) { admin }
    let(:license) { ::License.current || build(:license) }

    before do
      enable_admin_mode!(current_user)
      stub_saas_features(gitlab_com_subscriptions: false)
      stub_licensed_features(orbit: true)
      stub_config(knowledge_graph: { 'enabled' => true })
      allow(::License).to receive(:current).and_return(license)
      allow(license).to receive(:online_cloud_license?).and_return(true)
    end

    it { expect_allowed(:start_orbit_trial) }

    context 'when Orbit is not configured, so the trial would run with no use' do
      before do
        stub_config(knowledge_graph: { 'enabled' => false })
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the instance license does not include Orbit' do
      before do
        stub_licensed_features(orbit: false)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the instance holds the Orbit promo add-on' do
      before do
        create(:gitlab_subscription_add_on_purchase, :orbit_promo, :self_managed)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the instance has no online cloud license' do
      before do
        allow(license).to receive(:online_cloud_license?).and_return(false)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'when the user is not an administrator' do
      let(:current_user) { user }

      it { expect_disallowed(:start_orbit_trial) }
    end

    context 'on GitLab.com' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true)
      end

      it { expect_disallowed(:start_orbit_trial) }
    end
  end

  describe 'read_orbit_instance_access' do
    let(:current_user) { admin }

    before do
      enable_admin_mode!(current_user)
      stub_saas_features(gitlab_com_subscriptions: false)
    end

    it { expect_allowed(:read_orbit_instance_access) }

    context 'when the user is not an administrator' do
      let(:current_user) { user }

      it { expect_disallowed(:read_orbit_instance_access) }
    end

    context 'on GitLab.com' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true)
      end

      it { expect_disallowed(:read_orbit_instance_access) }
    end
  end

  describe 'designating account beneficiaries' do
    let_it_be(:enterprise_group) { create(:group) }
    let_it_be(:enterprise_user) { create(:user, enterprise_group: enterprise_group) }

    where(:saas_feature_available, :is_enterprise_user, :allowed) do
      true   | false  | true
      true   | true   | false
      false  | false  | false
      false  | true   | false
    end

    with_them do
      let(:current_user) { is_enterprise_user ? enterprise_user : user }

      before do
        stub_saas_features(designated_account_beneficiaries: saas_feature_available)
      end

      it 'matches expected permission' do
        if allowed
          expect_allowed(:create_designated_account_beneficiaries)
        else
          expect_disallowed(:create_designated_account_beneficiaries)
        end
      end
    end
  end

  describe 'enterprise user disallowed personal snippets' do
    where(:is_enterprise_user, :allow_personal_snippets, :allowed) do
      true   | false  | false
      true   | true   | true
      false  | false  | true
      false  | true   | true
    end

    before do
      stub_licensed_features(allow_personal_snippets: true)
      stub_saas_features(allow_personal_snippets: true)
    end

    with_them do
      let(:enterprise_group) do
        create(:group).tap { |group| group.update!(allow_personal_snippets: allow_personal_snippets) }
      end

      let(:enterprise_user) { create(:user, enterprise_group: enterprise_group) }
      let(:current_user) { is_enterprise_user ? enterprise_user : user }

      it 'matches expected permission' do
        if allowed
          expect_allowed(:create_snippet)
        else
          expect_disallowed(:create_snippet)
        end
      end
    end
  end

  describe ':assign_default_duo_group' do
    describe 'When the instance is SAAS', :saas do
      context 'with no user assignments' do
        before do
          stub_application_setting(duo_features_enabled: true)
        end

        it { expect_disallowed(:assign_default_duo_group) }
      end

      it { expect_disallowed(:assign_default_duo_group) }
    end

    context 'with duo user assignments' do
      let_it_be(:groups) { create_list(:group, 2, reporters: current_user) }

      let_it_be(:duo_pro_add_on) { create(:gitlab_subscription_add_on, :duo_pro) }

      let_it_be(:add_on_purchases) do
        [
          create(:gitlab_subscription_add_on_purchase, namespace: groups[0], add_on: duo_pro_add_on),
          create(:gitlab_subscription_add_on_purchase, namespace: groups[1], add_on: duo_pro_add_on),
          create(:gitlab_subscription_add_on_purchase, :duo_enterprise, namespace: groups[0])
        ]
      end

      let_it_be(:purchases_to_assign) { add_on_purchases }

      let_it_be(:user_assignments) do
        purchases_to_assign.map do |purchase|
          create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: purchase, user: current_user)
        end
      end

      let(:duo_features_enabled) { true }
      let(:amazon_q_enabled) { false }

      before do
        stub_application_setting(duo_features_enabled: duo_features_enabled)

        allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_enabled)
      end

      context 'with seats assigned to user' do
        using RSpec::Parameterized::TableSyntax

        # Since this policy work with logical AND operator
        # We only need to test when one variable is false and the rest is true to validate it works correctly
        # This make this test more intelligible
        where(:amazon_q_enabled, :duo_features_enabled, :allowed?) do
          false | false | false
          true  | true  | false
          false | true  | true
        end

        with_them do
          it 'allows the user accordingly' do
            if allowed?
              expect_allowed(:assign_default_duo_group)
            else
              expect_disallowed(:assign_default_duo_group)
            end
          end
        end
      end
    end
  end

  describe ':update_governing_knowledge_graph_namespace' do
    context 'when SaaS', :saas, :saas_gitlab_com_subscriptions do
      context 'when the knowledge_graph_billing feature flag is disabled' do
        before do
          stub_feature_flags(knowledge_graph_billing: false)
        end

        it { expect_disallowed(:update_governing_knowledge_graph_namespace) }
      end

      context 'when user has no eligible candidate namespaces' do
        it { expect_disallowed(:update_governing_knowledge_graph_namespace) }
      end

      context 'when user has a namespace with the orbit_promo add-on and Orbit enabled' do
        let_it_be(:group) { create(:group, developers: current_user) }

        before_all do
          create(:gitlab_subscription_add_on_purchase, :orbit_promo, namespace: group)
          create(:knowledge_graph_enabled_namespace, namespace: group)
        end

        it { expect_allowed(:update_governing_knowledge_graph_namespace) }
      end
    end

    context 'when self-managed' do
      let_it_be(:group) { create(:group, developers: current_user) }

      it { expect_disallowed(:update_governing_knowledge_graph_namespace) }
    end
  end

  describe 'reading incident management associations instance-wide' do
    %i[read_incident_management_oncall_schedule read_incident_management_escalation_policy].each do |ability|
      describe ":#{ability}" do
        context 'when the user is an admin' do
          let(:current_user) { admin }

          context 'when admin mode is enabled', :enable_admin_mode do
            it { expect_allowed(ability) }
          end

          context 'when admin mode is disabled' do
            it { expect_disallowed(ability) }
          end
        end

        context 'when the user is not an admin' do
          it { expect_disallowed(ability) }
        end
      end
    end
  end

  describe 'read_dedicated_hosted_runner_usage' do
    context 'for a regular user' do
      it { expect_disallowed(:read_dedicated_hosted_runner_usage) }
    end

    context 'with an admin' do
      let(:current_user) { admin }

      context 'when admin mode is enabled', :enable_admin_mode do
        context 'on a non-dedicated instance' do
          before do
            stub_application_setting(gitlab_dedicated_instance: false)
          end

          it { expect_disallowed(:read_dedicated_hosted_runner_usage) }
        end

        context 'on a dedicated instance' do
          before do
            stub_application_setting(gitlab_dedicated_instance: true)
          end

          it { expect_allowed(:read_dedicated_hosted_runner_usage) }
        end
      end

      context 'when admin mode is disabled' do
        before do
          stub_application_setting(gitlab_dedicated_instance: true)
        end

        it { expect_disallowed(:read_dedicated_hosted_runner_usage) }
      end
    end

    context 'with anonymous' do
      let(:current_user) { nil }

      before do
        stub_application_setting(gitlab_dedicated_instance: true)
      end

      it { expect_disallowed(:read_dedicated_hosted_runner_usage) }
    end
  end
end
