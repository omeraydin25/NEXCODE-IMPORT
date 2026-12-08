# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Sidebars::Projects::Menus::SecurityComplianceMenu, feature_category: :navigation do
  # Reloaded so the `secrets_manager` association cached on the shared record
  # does not leak between examples that provision it differently.
  let_it_be_with_reload(:project) { create(:project) }

  let(:user) { project.first_owner }
  let(:show_promotions) { true }
  let(:show_discover_project_security) { true }
  let(:context) { Sidebars::Projects::Context.new(current_user: user, container: project, show_promotions: show_promotions, show_discover_project_security: show_discover_project_security) }

  subject(:items) { described_class.new(context).renderable_items.find { |i| i.item_id == item_id } }

  describe '#link' do
    subject(:menu) { described_class.new(context) }

    let(:show_promotions) { false }
    let(:show_discover_project_security) { false }

    using RSpec::Parameterized::TableSyntax

    where(:show_discover_project_security, :security_dashboard_feature, :dependency_scanning_feature, :audit_events_feature, :expected_link) do
      true  | true  | true  | true  | '/-/security/discover'
      false | true  | true  | true  | '/-/security/dashboard'
      false | false | true  | true  | '/-/dependencies'
      false | false | false | true  | '/-/audit_events'
      false | false | false | false | '/-/security/configuration'
    end

    with_them do
      it 'returns the expected link' do
        stub_licensed_features(security_dashboard: security_dashboard_feature, audit_events: audit_events_feature, dependency_scanning: dependency_scanning_feature)

        expect(menu.link).to include(expected_link)
      end
    end

    context 'when no security menu item and show promotions' do
      let(:user) { nil }

      it 'returns nil', :aggregate_failures do
        expect(menu.renderable_items).to be_empty
        expect(menu.link).to be_nil
      end
    end
  end

  describe 'Menu items' do
    describe 'with read_vulnerablity custom role permission' do
      subject(:renderable_items) { described_class.new(context).renderable_items.map(&:item_id) }

      before do
        stub_licensed_features(
          security_dashboard: true, audit_events: true, dependency_scanning: true, custom_roles: true, license_scanning: true
        )

        role = create(:member_role, :guest, :read_vulnerability, namespace: project.group)
        create(:group_member, :guest, user: guest, source: project.group, member_role: role)
      end

      let(:guest) { create(:user) }
      let(:context) { Sidebars::Projects::Context.new(current_user: guest, container: project, show_promotions: false, show_discover_project_security: false) }

      context 'with a public project' do
        let_it_be(:project) { create(:project, :public, :in_group) }

        it { expect(renderable_items).to match_array([:dashboard, :vulnerability_report]) }
      end

      context 'with a private project' do
        let_it_be(:project) { create(:project, :private, :in_group) }

        it { expect(renderable_items).to match_array([:dashboard, :vulnerability_report]) }
      end
    end

    describe 'Configuration' do
      let(:item_id) { :configuration }

      describe '#sidebar_security_configuration_paths' do
        let(:expected_security_configuration_paths) do
          %w[
            projects/security/configuration#show
            projects/security/sast_configuration#show
            projects/security/api_fuzzing_configuration#show
            projects/security/dast_configuration#show
            projects/security/dast_profiles#show
            projects/security/dast_site_profiles#new
            projects/security/dast_site_profiles#edit
            projects/security/dast_scanner_profiles#new
            projects/security/dast_scanner_profiles#edit
            projects/security/corpus_management#show
            projects/security/secret_detection_configuration#show
          ]
        end

        it 'includes all the security configuration paths' do
          expect(subject.active_routes[:path]).to match_array expected_security_configuration_paths
        end
      end

      describe 'New indicator' do
        let(:nav_item) { items }
        let(:callout_feature_name) { 'security_configuration_nav_indicator' }

        before do
          stub_licensed_features(security_scan_profiles: true)
        end

        it_behaves_like 'a security nav item with the New indicator'

        context 'when the user is a Developer' do
          let(:user) { create(:user, developer_of: project) }

          around do |example|
            travel_to(::Security::NavIndicator::EXPIRES_ON - 1.day) { example.run }
          end

          it 'does not add a badge to the menu item' do
            expect(items.badge).to be_nil
          end
        end
      end
    end

    describe 'Discover Security and compliance' do
      let(:item_id) { :discover_project_security }

      context 'when show_discover_project_security is true' do
        it { is_expected.not_to be_nil }

        it 'exposes Feature Library metadata', :aggregate_failures do
          serialized = items.serialize_for_super_sidebar

          expect(serialized[:library_icon]).to eq('shield')
          expect(serialized[:description]).to be_present
        end
      end

      context 'when show_discover_project_security is not true' do
        let(:show_discover_project_security) { false }

        it { is_expected.to be_nil }
      end
    end

    describe 'Security Dashboard' do
      let(:item_id) { :dashboard }

      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when user can access security dashboard' do
        it { is_expected.not_to be_nil }
      end

      context 'when user cannot access security dashboard' do
        let(:user) { nil }

        it { is_expected.to be_nil }
      end
    end

    describe 'Vulnerability Report' do
      let(:item_id) { :vulnerability_report }

      before do
        stub_licensed_features(security_dashboard: true)
      end

      context 'when user can access vulnerabilities report' do
        it { is_expected.not_to be_nil }
      end

      context 'when user cannot access vulnerabilities report' do
        let(:user) { nil }

        it { is_expected.to be_nil }
      end
    end

    describe 'On Demand Scans' do
      let(:item_id) { :on_demand_scans }

      before do
        stub_licensed_features(security_on_demand_scans: true)
      end

      context 'when user can access vulnerabilities report' do
        it { is_expected.not_to be_nil }
      end

      context 'when user cannot access vulnerabilities report' do
        let(:user) { nil }

        it { is_expected.to be_nil }
      end

      context 'when FIPS mode is enabled' do
        let(:user) { project.first_owner }

        before do
          allow(::Gitlab::FIPS).to receive(:enabled?).and_return(true)
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :read_on_demand_dast_scan, project).and_return(true)
        end

        it { is_expected.not_to be_nil }
      end
    end

    describe 'Dependency List' do
      let(:item_id) { :dependency_list }

      before do
        stub_licensed_features(dependency_scanning: true)
      end

      context 'when user can access dependency list' do
        it { is_expected.not_to be_nil }
      end

      context 'when user cannot access dependency list' do
        let(:user) { nil }

        it { is_expected.to be_nil }
      end
    end

    describe 'Policies' do
      let(:item_id) { :scan_policies }

      before do
        stub_licensed_features(security_orchestration_policies: true)
      end

      context 'when user can access policies tab' do
        it { is_expected.not_to be_nil }
      end

      context 'when user cannot access policies tab' do
        let(:user) { nil }

        it { is_expected.to be_nil }
      end
    end

    describe 'Policy Store' do
      # The experiment is opted into on the root group's settings, so this needs a group-owned
      # project rather than the personal-namespace project the rest of this file uses.
      let_it_be_with_reload(:store_group) { create(:group) }
      let_it_be(:store_project) { create(:project, group: store_group) }
      let_it_be(:store_owner) { create(:user, owner_of: store_group) }
      let_it_be(:store_guest) { create(:user, guest_of: store_group) }

      let(:item_id) { :policy_store }
      let(:project) { store_project }
      let(:user) { store_owner }

      before do
        stub_licensed_features(security_orchestration_policies: true)
        stub_application_setting(policy_store_experiment_enabled: true)
        store_group.namespace_settings.update!(policy_store_experiment_enabled: true)
      end

      it { is_expected.not_to be_nil }

      it 'links to the read-only project surface' do
        expect(subject.title).to eq('Policy store')
        expect(subject.link).to include('/-/security/policy_store')
      end

      it 'exposes Feature Library metadata', :aggregate_failures do
        serialized = subject.serialize_for_super_sidebar

        expect(serialized[:tier]).to eq(:ultimate)
        expect(serialized).to include(:description, :library_icon)
      end

      context 'when the security_policies_v2 feature flag is disabled' do
        before do
          stub_feature_flags(security_policies_v2: false)
        end

        it { is_expected.to be_nil }
      end

      context 'when the experiment is disabled at the instance level' do
        before do
          stub_application_setting(policy_store_experiment_enabled: false)
        end

        it { is_expected.to be_nil }
      end

      context 'when the experiment is disabled for the root group' do
        before do
          store_group.namespace_settings.update!(policy_store_experiment_enabled: false)
        end

        it { is_expected.to be_nil }
      end

      # A guest rather than a nil user: a nil user is already rejected by
      # can_access_some_page?, so it would pass even without the permission check.
      context 'when the user cannot read policies' do
        let(:user) { store_guest }

        it { is_expected.to be_nil }
      end

      context 'when the feature is not licensed' do
        before do
          stub_licensed_features(security_orchestration_policies: false)
        end

        it { is_expected.to be_nil }
      end

      # The experiment is opted into on the root group, so a project with no
      # group can never be in it however the instance setting is configured.
      context 'when the project is in a personal namespace' do
        let_it_be(:personal_project) { create(:project) }

        let(:project) { personal_project }
        let(:user) { personal_project.first_owner }

        it { is_expected.to be_nil }
      end
    end

    describe 'Dependency Firewall', :saas_dependency_firewall do
      # The firewall is enabled on the root group's settings, so this needs a group-owned project
      # rather than the personal-namespace project the rest of this file uses.
      let_it_be_with_reload(:root_group) { create(:group) }
      let_it_be(:group_project) { create(:project, group: root_group) }
      let_it_be(:group_owner) { create(:user, owner_of: root_group) }
      let_it_be(:group_guest) { create(:user, guest_of: root_group) }

      let(:item_id) { :dependency_firewall }
      let(:project) { group_project }
      let(:user) { group_owner }

      before do
        stub_licensed_features(dependency_firewall: true, security_orchestration_policies: true)
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)
      end

      it { is_expected.not_to be_nil }

      context 'when the dependency_firewall_access feature flag is disabled' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it { is_expected.to be_nil }
      end

      context 'when the dependency firewall is not licensed' do
        before do
          stub_licensed_features(dependency_firewall: false, security_orchestration_policies: true)
        end

        it { is_expected.to be_nil }
      end

      context 'when the dependency firewall is disabled for the root namespace' do
        before do
          root_group.namespace_settings.update!(dependency_firewall_enabled: false)
        end

        it { is_expected.to be_nil }
      end

      # a guest, not a nil user: a nil user is already rejected by can_access_some_page?,
      # so it would pass even if the permission check were removed
      context 'when the user cannot read security orchestration policies' do
        let(:user) { group_guest }

        it { is_expected.to be_nil }
      end
    end

    describe 'Audit events' do
      let(:item_id) { :audit_events }

      context 'when user can access audit events' do
        it { is_expected.not_to be_nil }

        context 'when feature audit events is licensed' do
          before do
            stub_licensed_features(audit_events: true)
          end

          it { is_expected.not_to be_nil }
        end

        context 'when feature audit events is not licensed' do
          before do
            stub_licensed_features(audit_events: false)
          end

          context 'when show promotions is enabled' do
            it { is_expected.not_to be_nil }
          end

          context 'when show promotions is disabled' do
            let(:show_promotions) { false }

            it { is_expected.to be_nil }
          end
        end
      end

      context 'when user cannot access audit events' do
        let(:user) { nil }

        it { is_expected.to be_nil }
      end
    end

    describe 'Compliance center' do
      let(:item_id) { :compliance }

      context 'when project_level_compliance_dashboard feature is enabled' do
        before do
          stub_licensed_features(project_level_compliance_dashboard: true)
        end

        context 'when project is in personal namespace' do
          it { is_expected.to be_nil }
        end

        context 'when project is in group' do
          let_it_be(:user) { create(:user) }
          let_it_be(:project) { create(:project, :private, :in_group) }

          context 'when user is an owner' do
            before_all do
              project.add_owner(user)
            end

            it { is_expected.not_to be_nil }
          end

          context 'when user is a security manager' do
            before_all do
              project.add_security_manager(user)
            end

            it { is_expected.not_to be_nil }
          end

          context 'when user is assigned a custom role with `read_compliance_dashboard` ability' do
            let_it_be(:member_role) { create(:member_role, :guest, :read_compliance_dashboard, namespace: project.group) }
            let_it_be(:member) { create(:project_member, :guest, user: user, source: project, member_role: member_role) }

            before do
              stub_licensed_features(project_level_compliance_dashboard: true, custom_roles: true)
            end

            it { is_expected.not_to be_nil }

            context 'when custom roles feature is disabled' do
              before do
                stub_licensed_features(project_level_compliance_dashboard: true, custom_roles: false)
              end

              it { is_expected.to be_nil }
            end
          end

          context 'when user is assigned a custom role with `admin_compliance_framework` ability' do
            let_it_be(:member_role) { create(:member_role, :guest, :admin_compliance_framework, namespace: project.group) }
            let_it_be(:member) { create(:project_member, :guest, user: user, source: project, member_role: member_role) }

            before do
              stub_licensed_features(project_level_compliance_dashboard: true, custom_roles: true)
            end

            it { is_expected.not_to be_nil }

            context 'when custom roles feature is disabled' do
              before do
                stub_licensed_features(project_level_compliance_dashboard: true, custom_roles: false)
              end

              it { is_expected.to be_nil }
            end
          end
        end
      end

      context 'when project_level_compliance_dashboard feature is not enabled' do
        it { is_expected.to be_nil }
      end
    end

    describe 'Secrets manager' do
      let(:item_id) { :secrets_manager }
      let_it_be_with_reload(:secrets_manager) { build(:project_secrets_manager, project: project) }
      let_it_be(:reporter) { create(:user).tap { |u| project.add_reporter(u) } }

      let(:secrets_manager_menu_item) do
        described_class.new(context).renderable_items.find { |i| i.item_id == item_id }
      end

      before_all do
        secrets_manager.activate!
      end

      before do
        # SM availability requires enrollment; the entitlement-aware policy also
        # requires an entitled namespace. Enroll + entitle by default so positive-path
        # tests are reachable. Negative-path tests override the license or enrollment.
        enroll_instance_in_secrets_manager
      end

      context 'when all conditions are met' do
        before do
          stub_licensed_features(native_secrets_management: true)
        end

        it { is_expected.not_to be_nil }
      end

      context 'with the New badge' do
        it_behaves_like 'secrets manager nav item with a New badge'
      end

      context 'when not enrolled' do
        before do
          stub_licensed_features(native_secrets_management: true)
          stub_application_setting(secrets_manager_instance_enrolled: false)
        end

        it { is_expected.to be_nil }
      end

      context 'when user does not have read_project_secrets permission' do
        let(:guest) { create(:user) }
        let(:context) { Sidebars::Projects::Context.new(current_user: guest, container: project) }

        before do
          stub_licensed_features(native_secrets_management: true)
        end

        it { is_expected.to be_nil }
      end

      context 'when feature license is disabled' do
        before do
          stub_licensed_features(native_secrets_management: false)
        end

        it { is_expected.to be_nil }
      end

      context 'when not on SaaS' do
        before do
          stub_licensed_features(native_secrets_management: true)
        end

        context 'when secrets manager is active' do
          let(:user) { reporter }

          it 'shows the item to a Reporter without looking up OpenBao capabilities' do
            expect(::SecretsManagement::UserPermissions::ProjectEffectiveCapabilitiesService).not_to receive(:new)

            expect(secrets_manager_menu_item).not_to be_nil
          end
        end
      end

      context 'on SaaS', :saas do
        # The entitlement is resolved for the project's root namespace, which must be a root group.
        let_it_be(:group) { create(:group) }
        # On SaaS a project is available only once its namespace is enrolled.
        let_it_be(:enrollment) { create(:secrets_manager_namespace_enrollment, namespace: group) }
        let_it_be(:group_project) { create(:project, group: group) }
        let_it_be(:owner) { create(:user).tap { |u| group_project.add_owner(u) } }
        let_it_be(:reporter) { create(:user).tap { |u| group_project.add_reporter(u) } }
        let_it_be_with_reload(:group_project_secrets_manager) do
          create(:project_secrets_manager, project: group_project)
        end

        let(:user) { reporter }
        let(:context) do
          Sidebars::Projects::Context.new(
            current_user: user, container: group_project,
            show_promotions: show_promotions, show_discover_project_security: show_discover_project_security
          )
        end

        before_all do
          group_project_secrets_manager.activate!
        end

        before do
          stub_licensed_features(native_secrets_management: true)
        end

        %i[trial paid offline_paid blocked].each do |state|
          context "when the entitlement state is #{state}" do
            before do
              stub_secrets_manager_entitlement(state: state)
            end

            it 'shows the item to a Reporter' do
              expect(items).not_to be_nil
            end
          end
        end

        context 'when the entitlement state is trial_eligible' do
          before do
            stub_secrets_manager_entitlement(state: :trial_eligible)
          end

          it { is_expected.to be_nil }
        end

        context 'when the entitlement state is ineligible' do
          before do
            stub_secrets_manager_entitlement(state: :ineligible)
          end

          it { is_expected.to be_nil }
        end

        context 'when secrets manager is not provisioned but the namespace is entitled' do
          let_it_be(:unprovisioned_project) { create(:project, group: group) }
          let_it_be(:owner) { create(:user).tap { |u| unprovisioned_project.add_owner(u) } }
          let_it_be(:reporter) { create(:user).tap { |u| unprovisioned_project.add_reporter(u) } }
          let_it_be(:developer) { create(:user).tap { |u| unprovisioned_project.add_developer(u) } }
          let_it_be(:maintainer) { create(:user).tap { |u| unprovisioned_project.add_maintainer(u) } }

          let(:context) do
            Sidebars::Projects::Context.new(
              current_user: user, container: unprovisioned_project,
              show_promotions: show_promotions, show_discover_project_security: show_discover_project_security
            )
          end

          let_it_be(:group_owner) { create(:user).tap { |u| group.add_owner(u) } }

          provisioning_roles = %i[owner maintainer developer]

          %i[trial paid offline_paid].each do |state|
            context "when the entitlement state is #{state}" do
              before do
                stub_secrets_manager_entitlement(state: state)
              end

              # Reporters can neither provision nor start the trial or enable the add-on.
              it { is_expected.to be_nil }

              it 'does not resolve OpenBao capabilities' do
                expect(::SecretsManagement::UserPermissions::ProjectEffectiveCapabilitiesService)
                  .not_to receive(:new)

                secrets_manager_menu_item
              end

              provisioning_roles.each do |role|
                context "when the user is a project #{role}" do
                  let(:user) { public_send(role) }

                  it 'shows the item, since they can provision' do
                    expect(items).not_to be_nil
                  end
                end
              end

              context 'when the user is a top-level group Owner' do
                let(:user) { group_owner }

                it 'shows the item, since they can start the trial' do
                  expect(items).not_to be_nil
                end
              end
            end
          end

          # `blocked` denies writes, so provisioning is off the table, but the page still renders
          # its setup state and the trial action for a top-level group Owner.
          context 'when the entitlement state is blocked' do
            before do
              stub_secrets_manager_entitlement(state: :blocked)
            end

            provisioning_roles.each do |role|
              context "when the user is a project #{role}" do
                let(:user) { public_send(role) }

                it { is_expected.to be_nil }
              end
            end

            context 'when the user is a top-level group Owner' do
              let(:user) { group_owner }

              it 'shows the item' do
                expect(items).not_to be_nil
              end
            end
          end

          # Projects deny reads in `trial_eligible`, so both the page and the item stay hidden.
          %i[trial_eligible ineligible].each do |state|
            context "when the entitlement state is #{state}" do
              let(:user) { group_owner }

              before do
                stub_secrets_manager_entitlement(state: state)
              end

              it { is_expected.to be_nil }
            end
          end
        end

        context 'when secrets manager is provisioning' do
          let_it_be(:provisioning_project) { create(:project, group: group) }
          let_it_be(:owner) { create(:user).tap { |u| provisioning_project.add_owner(u) } }
          let_it_be(:reporter) { create(:user).tap { |u| provisioning_project.add_reporter(u) } }
          let_it_be(:provisioning_sm) { create(:project_secrets_manager, project: provisioning_project) }

          let(:context) do
            Sidebars::Projects::Context.new(
              current_user: user, container: provisioning_project,
              show_promotions: show_promotions, show_discover_project_security: show_discover_project_security
            )
          end

          let_it_be(:group_owner) { create(:user).tap { |u| group.add_owner(u) } }

          %i[trial paid offline_paid].each do |state|
            context "when the entitlement state is #{state}" do
              before do
                stub_secrets_manager_entitlement(state: state)
              end

              it { is_expected.to be_nil }

              context 'when the user is a project Owner' do
                let(:user) { owner }

                it 'shows the item while provisioning' do
                  expect(items).not_to be_nil
                end
              end
            end
          end

          context 'when the entitlement state is blocked' do
            before do
              stub_secrets_manager_entitlement(state: :blocked)
            end

            context 'when the user is a project Owner' do
              let(:user) { owner }

              it { is_expected.to be_nil }
            end

            context 'when the user is a top-level group Owner' do
              let(:user) { group_owner }

              it 'shows the item while provisioning' do
                expect(items).not_to be_nil
              end
            end
          end
        end
      end
    end
  end

  describe 'Feature Library metadata' do
    using RSpec::Parameterized::TableSyntax

    subject(:item) do
      described_class.new(context).renderable_items.find { |i| i.item_id == item_id }
    end

    context 'with Ultimate items' do
      before do
        stub_licensed_features(
          security_dashboard: true,
          security_on_demand_scans: true,
          dependency_scanning: true,
          security_orchestration_policies: true
        )
      end

      where(:item_id) do
        %i[dashboard vulnerability_report on_demand_scans dependency_list scan_policies]
      end

      with_them do
        it 'tags the item as an Ultimate feature', :aggregate_failures do
          serialized = item.serialize_for_super_sidebar

          expect(serialized[:tier]).to eq(:ultimate)
          expect(serialized).to include(:description, :library_icon)
        end
      end
    end

    describe 'Audit events' do
      let(:item_id) { :audit_events }

      before do
        stub_licensed_features(audit_events: true)
      end

      it 'tags the item as a Premium feature', :aggregate_failures do
        serialized = item.serialize_for_super_sidebar

        expect(serialized[:tier]).to eq(:premium)
        expect(serialized).to include(:description, :library_icon)
      end
    end

    describe 'Compliance center' do
      let(:item_id) { :compliance }
      let_it_be(:user) { create(:user) }
      let_it_be(:project) { create(:project, :private, :in_group) }

      before_all do
        project.add_owner(user)
      end

      before do
        stub_licensed_features(project_level_compliance_dashboard: true)
      end

      it 'tags the item as an Ultimate feature', :aggregate_failures do
        serialized = item.serialize_for_super_sidebar

        expect(serialized[:tier]).to eq(:ultimate)
        expect(serialized).to include(:description, :library_icon)
      end
    end

    describe 'Secrets manager' do
      let(:item_id) { :secrets_manager }
      let_it_be(:secrets_manager, freeze: false) { build(:project_secrets_manager, project: project) }

      before_all do
        secrets_manager.activate!
      end

      before do
        enroll_instance_in_secrets_manager
        stub_licensed_features(native_secrets_management: true)
      end

      it 'exposes Feature Library metadata with add_on tier', :aggregate_failures do
        serialized = item.serialize_for_super_sidebar

        expect(serialized).to include(:description, :library_icon, :tier)
        expect(serialized[:tier]).to eq(:add_on)
      end
    end
  end
end
