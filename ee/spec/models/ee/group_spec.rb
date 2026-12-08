# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Group, feature_category: :groups_and_projects do
  include LoginHelpers
  using RSpec::Parameterized::TableSyntax
  include ReactiveCachingHelpers
  include RolesHelpers

  let(:group) { create(:group) }

  it { is_expected.to include_module(EE::Group) }
  it { is_expected.to be_kind_of(ReactiveCaching) }

  describe 'associations' do
    # shoulda-matchers attempts to set the association to nil to ensure
    # the presence check works, but since this is a private method that
    # method can't be called with a public_send.
    it { is_expected.to have_one(:file_template_project).through(:namespace_template_setting).class_name('Project') }
    it { is_expected.to have_many(:ip_restrictions) }
    it { is_expected.to have_many(:allowed_email_domains) }
    it { is_expected.to have_many(:compliance_management_frameworks) }
    it { is_expected.to have_one(:google_cloud_platform_workload_identity_federation_integration) }
    it { is_expected.to have_one(:amazon_q_integration) }
    it { is_expected.to have_one(:group_wiki_repository) }
    it { is_expected.to have_one(:group_push_rule).inverse_of(:group).with_foreign_key(:group_id) }
    it { is_expected.to have_many(:saml_group_links) }
    it { is_expected.to have_many(:epics) }
    it { is_expected.to have_many(:epic_boards).inverse_of(:group) }
    it { is_expected.to have_one(:group_merge_request_approval_setting) }
    it { is_expected.to have_many(:repository_storage_moves) }
    it { is_expected.to have_many(:iterations) }
    it { is_expected.to have_many(:iterations_cadences) }
    it { is_expected.to have_many(:approval_rules).class_name('ApprovalRules::ApprovalGroupRule').inverse_of(:group) }
    it { is_expected.to have_many(:epic_board_recent_visits).inverse_of(:group) }
    it { is_expected.to have_many(:external_audit_event_destinations) }
    it { is_expected.to have_many(:external_audit_event_streaming_destinations) }
    it { is_expected.to have_many(:google_cloud_logging_configurations) }
    it { is_expected.to have_many(:amazon_s3_configurations) }
    it { is_expected.to have_one(:analytics_dashboards_pointer) }
    it { is_expected.to have_one(:analytics_dashboards_configuration_project) }
    it { is_expected.to have_one(:value_stream_dashboard_aggregation).with_foreign_key(:namespace_id) }
    it { is_expected.to have_one(:index_status).class_name(Elastic::GroupIndexStatus).with_foreign_key(:namespace_id).dependent(:destroy) }
    it { is_expected.to have_many(:security_exclusions).class_name('Security::GroupSecurityExclusion') }
    it { is_expected.to have_many(:enterprise_users).through(:enterprise_user_details).source(:user) }
    it { is_expected.to have_many(:subscription_seat_assignments).class_name('GitlabSubscriptions::SeatAssignment') }
    it { is_expected.to have_many(:custom_lifecycles).class_name('WorkItems::Statuses::Custom::Lifecycle') }

    it 'has many ai_feature_settings' do
      is_expected.to have_many(:ai_feature_settings)
         .class_name('Ai::ModelSelection::NamespaceFeatureSetting')
         .with_foreign_key(:namespace_id)
         .inverse_of(:namespace)
    end

    it 'has many enterprise_user_details' do
      is_expected.to have_many(:enterprise_user_details)
          .class_name('UserDetail')
          .with_foreign_key(:enterprise_group_id)
          .inverse_of(:enterprise_group)
    end

    it 'has many ssh_certificates' do
      is_expected.to have_many(:ssh_certificates).class_name('Groups::SshCertificate')
        .with_foreign_key(:namespace_id).inverse_of(:group)
    end

    it 'has many configured_ai_catalog_items' do
      is_expected.to have_many(:configured_ai_catalog_items).class_name('Ai::Catalog::ItemConsumer')
        .inverse_of(:group)
    end

    it_behaves_like 'model with wiki' do
      let(:container) { create(:group, :nested, :wiki_repo) }
      let(:container_without_wiki) { create(:group, :nested) }
    end
  end

  describe 'scopes' do
    describe '.with_custom_file_templates' do
      let_it_be(:excluded_group) { create(:group) }
      let(:included_group) { create(:group) }
      let(:project) { create(:project, namespace: included_group) }

      before do
        stub_licensed_features(custom_file_templates_for_namespace: true)

        create(:namespace_template_setting, namespace: included_group, file_template_project_id: project.id)
      end

      subject(:relation) { described_class.with_custom_file_templates }

      it { is_expected.to contain_exactly(included_group) }

      it 'preloads everything needed to show a valid checked_file_template_project' do
        group = relation.first

        expect { group.checked_file_template_project }.not_to exceed_query_limit(0)

        expect(group.checked_file_template_project).to be_present
      end
    end

    describe '.with_saml_provider' do
      subject(:relation) { described_class.with_saml_provider }

      it 'preloads saml_providers' do
        create(:saml_provider, group: group)

        expect(relation.first.association(:saml_provider)).to be_loaded
      end
    end

    describe '.root_namespaces_without_knowledge_graph_enabled_namespace' do
      let_it_be(:group) { create(:group) }
      let_it_be(:indexed_group) { create(:group) }
      let_it_be(:excluded_group) { create(:group) }
      let_it_be(:subgroup) { create(:group, :nested) }

      before do
        create(:knowledge_graph_enabled_namespace, namespace: indexed_group)
        create(:knowledge_graph_excluded_namespace, namespace: excluded_group)
      end

      it 'returns non-excluded groups without an enabled namespace' do
        expect(described_class.root_namespaces_without_knowledge_graph_enabled_namespace)
          .to include(group)
          .and exclude(indexed_group, excluded_group, subgroup)
      end
    end

    describe '.for_epics' do
      let_it_be(:epic1) { create(:epic) }
      let_it_be(:epic2) { create(:epic) }

      it 'returns groups only for selected epics' do
        epics = ::Epic.where(id: epic1)
        expect(described_class.for_epics(epics)).to contain_exactly(epic1.group)
      end
    end

    describe '.with_managed_accounts_enabled' do
      let_it_be(:group_with_with_managed_accounts_enabled) { create(:group_with_managed_accounts) }
      let_it_be(:group_without_managed_accounts_enabled) { create(:group) }

      subject { described_class.with_managed_accounts_enabled }

      it 'includes the groups that has managed accounts enabled' do
        expect(subject).to contain_exactly(group_with_with_managed_accounts_enabled)
      end
    end

    describe '.user_is_member' do
      let_it_be(:user) { create(:user) }
      let_it_be(:not_member_group) { create(:group) }
      let_it_be(:shared_group) { create(:group) }
      let_it_be(:direct_group) { create(:group) }
      let_it_be(:inherited_group) { create(:group, parent: direct_group) }
      let_it_be(:group_link) { create(:group_group_link, shared_group: shared_group, shared_with_group: direct_group) }
      let_it_be(:minimal_access_group) { create(:group) }

      before_all do
        direct_group.add_guest(user)
        create(:group_member, :minimal_access, user: user, source: minimal_access_group)
      end

      it 'returns only groups where user is direct or indirect member ignoring minimal access level' do
        expect(described_class.user_is_member(user)).to match_array([shared_group, direct_group, inherited_group])
      end
    end

    describe '.invited_groups_in_groups_for_hierarchy' do
      let_it_be(:group) { create(:group) }
      let_it_be(:sub_group) { create(:group, parent: group) }
      let_it_be(:ancestor_invited_group) { create(:group) }
      let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
      let_it_be(:invited_guest_group) { create(:group) }
      let_it_be(:sub_invited_group) { create(:group) }
      let_it_be(:internal_invited_group) { create(:group, parent: group) }

      before_all do
        create(:group_group_link)
        create(:group_group_link, { shared_with_group: sub_invited_group, shared_group: sub_group })
        create(:group_group_link, { shared_with_group: invited_group, shared_group: group })
        create(:group_group_link, :guest, { shared_with_group: invited_guest_group, shared_group: group })
        create(:group_group_link, { shared_with_group: internal_invited_group, shared_group: group })
      end

      context 'with guests' do
        it 'includes all groups from group invites' do
          expect(described_class.invited_groups_in_groups_for_hierarchy(group))
            .to match_array([invited_guest_group, invited_group, sub_invited_group, internal_invited_group])
        end
      end

      context 'without guests' do
        it 'includes all groups from group invites' do
          expect(described_class.invited_groups_in_groups_for_hierarchy(group, true))
            .to match_array([invited_group, sub_invited_group, internal_invited_group])
        end
      end
    end

    describe '.invited_groups_in_projects_for_hierarchy' do
      let_it_be(:group) { create(:group) }
      let_it_be(:project) { create(:project, namespace: group) }
      let_it_be(:sub_group_project) { create(:project, namespace: create(:group, parent: group)) }
      let_it_be(:ancestor_invited_group) { create(:group) }
      let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
      let_it_be(:invited_guest_group) { create(:group) }
      let_it_be(:sub_invited_group) { create(:group) }
      let_it_be(:internal_invited_group) { create(:group, parent: group) }

      before_all do
        create(:project_group_link)
        create(:project_group_link, project: project, group: invited_group)
        create(:project_group_link, project: sub_group_project, group: sub_invited_group)
        create(:project_group_link, :guest, project: project, group: invited_guest_group)
        create(:project_group_link, project: project, group: internal_invited_group)
      end

      context 'with guests' do
        it 'includes all groups from group invites' do
          expect(described_class.invited_groups_in_projects_for_hierarchy(group))
            .to match_array([invited_group, sub_invited_group, invited_guest_group, internal_invited_group])
        end
      end

      context 'without guests' do
        it 'includes all groups from group invites' do
          expect(described_class.invited_groups_in_projects_for_hierarchy(group, true))
            .to match_array([invited_group, sub_invited_group, internal_invited_group])
        end
      end
    end

    describe '.by_repository_storage' do
      let_it_be(:group_with_wiki) { create(:group, :wiki_repo) }
      let_it_be(:group_without_wiki) { create(:group) }

      it 'filters group by repository storage name' do
        groups = described_class.by_repository_storage(group_with_wiki.repository_storage)
        expect(groups).to eq([group_with_wiki])
      end
    end

    describe '.not_indexed_in_elasticsearch' do
      let_it_be(:indexed_group) { create(:group) }
      let_it_be(:not_indexed_group) { create(:group) }

      before do
        create(:group_index_status, group: indexed_group)
      end

      it 'returns groups without an index status' do
        expect(described_class.not_indexed_in_elasticsearch).to contain_exactly(not_indexed_group)
      end
    end

    describe '.with_duo_template_project' do
      let_it_be(:group_with_duo_template) { create(:group) }
      let_it_be(:group_without_duo_template) { create(:group) }
      let_it_be(:group_without_setting) { create(:group) }

      before_all do
        create(:namespace_template_setting, namespace: group_with_duo_template,
          duo_template_project_id: create(:project).id)
        create(:namespace_template_setting, namespace: group_without_duo_template,
          duo_template_project_id: nil)
      end

      it 'returns groups that have a duo_template_project_id set' do
        expect(described_class.with_duo_template_project).to contain_exactly(group_with_duo_template)
      end

      it 'excludes groups with duo_template_project_id set to nil' do
        expect(described_class.with_duo_template_project).not_to include(group_without_duo_template)
      end

      it 'excludes groups without a namespace_template_setting' do
        expect(described_class.with_duo_template_project).not_to include(group_without_setting)
      end
    end
  end

  describe 'concerns' do
    it { is_expected.to include_module(::Ai::CustomizablePermission) }
  end

  describe 'validations' do
    context 'validates if custom_project_templates_group_id is allowed' do
      let(:subgroup_1) { create(:group, parent: group) }

      it 'rejects change if the assigned group is not a subgroup' do
        setting = group.build_namespace_template_setting(custom_project_templates_group_id: create(:group).id)

        expect(setting).not_to be_valid
        expect(setting.errors.messages[:custom_project_templates_group_id]).to match_array(['has to be a subgroup of the group'])
      end

      it 'allows value if the assigned value is from a subgroup' do
        setting = group.build_namespace_template_setting(custom_project_templates_group_id: subgroup_1.id)

        expect(setting).to be_valid
      end

      it 'rejects change if the assigned value is from a subgroup\'s descendant group' do
        subgroup_1_1 = create(:group, parent: subgroup_1)
        setting = group.build_namespace_template_setting(custom_project_templates_group_id: subgroup_1_1.id)

        expect(setting).not_to be_valid
      end

      it 'allows value when it is blank' do
        subgroup = create(:group, parent: group)
        setting = create(:namespace_template_setting, namespace: group, custom_project_templates_group_id: subgroup.id)

        setting.custom_project_templates_group_id = ""

        expect(setting).to be_valid
      end
    end
  end

  describe 'delegations' do
    it { is_expected.to delegate_method(:wiki_access_level).to(:group_feature) }
    it { is_expected.to delegate_method(:wiki_access_level=).to(:group_feature).with_arguments(:args) }
    it { is_expected.to delegate_method(:duo_availability).to(:namespace_settings) }
    it { is_expected.to delegate_method(:duo_availability=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:duo_remote_flows_enabled).to(:namespace_settings) }
    it { is_expected.to delegate_method(:lock_duo_remote_flows_enabled).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:duo_foundational_flows_availability).to(:namespace_settings) }
    it { is_expected.to delegate_method(:duo_foundational_flows_availability=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:duo_scheduled_triggers_availability).to(:namespace_settings) }

    it 'delegates duo_scheduled_triggers_availability= to namespace_settings' do
      is_expected.to delegate_method(:duo_scheduled_triggers_availability=).to(:namespace_settings)
        .with_arguments(:args)
    end

    it { is_expected.to delegate_method(:duo_custom_agents_availability).to(:namespace_settings) }
    it { is_expected.to delegate_method(:duo_custom_agents_availability=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:duo_custom_flows_availability).to(:namespace_settings) }
    it { is_expected.to delegate_method(:duo_custom_flows_availability=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:experiment_settings_allowed?).to(:namespace_settings) }
    it { is_expected.to delegate_method(:user_cap_enabled?).to(:namespace_settings) }
    it { is_expected.to delegate_method(:require_dpop_for_manage_api_endpoints?).to(:namespace_settings) }
    it { is_expected.to delegate_method(:require_dpop_for_manage_api_endpoints).to(:namespace_settings) }
    it { is_expected.to delegate_method(:require_dpop_for_manage_api_endpoints=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:disable_invite_members=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:disable_invite_members?).to(:namespace_settings) }
    it { is_expected.to delegate_method(:enterprise_users_extensions_marketplace_enabled=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:allow_personal_snippets).to(:namespace_settings) }
    it { is_expected.to delegate_method(:allow_personal_snippets=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:allow_personal_snippets?).to(:namespace_settings) }
    it { is_expected.to delegate_method(:policy_store_experiment_enabled).to(:namespace_settings) }
    it { is_expected.to delegate_method(:policy_store_experiment_enabled=).to(:namespace_settings).with_arguments(:args) }
    it { is_expected.to delegate_method(:policy_store_experiment_enabled?).to(:namespace_settings) }
  end

  describe '#policy_store_experiment_available?' do
    before do
      stub_licensed_features(security_orchestration_policies: true)
      stub_application_setting(policy_store_experiment_enabled: true)
    end

    it 'is available on a top-level group' do
      expect(group.policy_store_experiment_available?).to be(true)
    end

    context 'when the group is a subgroup' do
      let(:subgroup) { create(:group, parent: group) }

      it 'is available' do
        expect(subgroup.policy_store_experiment_available?).to be(true)
      end

      it "follows the top-level group's feature flag" do
        stub_feature_flags(security_policies_v2: subgroup)

        expect(subgroup.policy_store_experiment_available?).to be(false)
      end

      it "follows the top-level group's feature flag, not its parent's, when nested deeper" do
        nested_subgroup = create(:group, parent: subgroup)
        stub_feature_flags(security_policies_v2: subgroup)

        expect(nested_subgroup.policy_store_experiment_available?).to be(false)
      end
    end
  end

  describe '#policy_store_experiment_active?' do
    context 'when the security_policies_v2 feature flag is enabled' do
      where(:instance_enabled, :group_enabled, :expected) do
        [
          [false, false, false],
          [false, true,  false],
          [true,  false, false],
          [true,  true,  true]
        ]
      end

      with_them do
        before do
          stub_licensed_features(security_orchestration_policies: true)
          stub_application_setting(policy_store_experiment_enabled: instance_enabled)
          group.namespace_settings.update!(policy_store_experiment_enabled: group_enabled)
        end

        it { expect(group.policy_store_experiment_active?).to eq(expected) }
      end
    end

    context 'when the security_policies_v2 feature flag is disabled' do
      before do
        stub_feature_flags(security_policies_v2: false)
        stub_application_setting(policy_store_experiment_enabled: true)
        group.namespace_settings.update!(policy_store_experiment_enabled: true)
      end

      it 'is not active even when both toggles are on' do
        expect(group.policy_store_experiment_active?).to be(false)
      end
    end

    context 'when the security_orchestration_policies license is not available' do
      before do
        stub_licensed_features(security_orchestration_policies: false)
        stub_application_setting(policy_store_experiment_enabled: true)
        group.namespace_settings.update!(policy_store_experiment_enabled: true)
      end

      it 'is not active even when both toggles are on' do
        expect(group.policy_store_experiment_active?).to be(false)
      end
    end

    context 'when the group is a subgroup' do
      let(:subgroup) { create(:group, parent: group) }

      before do
        stub_licensed_features(security_orchestration_policies: true)
        stub_application_setting(policy_store_experiment_enabled: true)
      end

      it "is active when the top-level group opted in, whatever the subgroup's own setting", :aggregate_failures do
        group.namespace_settings.update!(policy_store_experiment_enabled: true)
        subgroup.namespace_settings.update!(policy_store_experiment_enabled: false)

        expect(subgroup.policy_store_experiment_active?).to be(true)
      end

      it 'is not active when only the subgroup opted in', :aggregate_failures do
        subgroup.namespace_settings.update!(policy_store_experiment_enabled: true)

        expect(subgroup.policy_store_experiment_active?).to be(false)
      end

      it "follows the top-level group's opt-in, not its parent's, when nested deeper" do
        nested_subgroup = create(:group, parent: subgroup)
        group.namespace_settings.update!(policy_store_experiment_enabled: true)

        expect(nested_subgroup.policy_store_experiment_active?).to be(true)
      end
    end
  end

  describe 'states' do
    it { is_expected.to be_ldap_sync_ready }

    context 'after the start transition' do
      it 'sets the last sync timestamp' do
        expect { group.start_ldap_sync }.to change { group.ldap_sync_last_sync_at }
      end
    end

    context 'after the finish transition' do
      it 'sets the state to started' do
        group.start_ldap_sync

        expect(group).to be_ldap_sync_started

        group.finish_ldap_sync
      end

      it 'sets last update and last successful update to the same timestamp' do
        group.start_ldap_sync

        group.finish_ldap_sync

        expect(group.ldap_sync_last_update_at)
          .to eq(group.ldap_sync_last_successful_update_at)
      end

      it 'clears previous error message on success' do
        group.start_ldap_sync
        group.mark_ldap_sync_as_failed('Error')
        group.start_ldap_sync

        group.finish_ldap_sync

        expect(group.ldap_sync_error).to be_nil
      end
    end

    context 'after the fail transition' do
      it 'sets the state to failed' do
        group.start_ldap_sync

        group.fail_ldap_sync

        expect(group).to be_ldap_sync_failed
      end

      it 'sets last update timestamp but not last successful update timestamp' do
        group.start_ldap_sync

        group.fail_ldap_sync

        expect(group.ldap_sync_last_update_at)
          .not_to eq(group.ldap_sync_last_successful_update_at)
      end
    end
  end

  describe '.groups_user_can' do
    let_it_be(:public_group) { create(:group, :public) }
    let_it_be(:internal_subgroup) { create(:group, :internal, parent: public_group) }
    let_it_be(:private_subgroup_1) { create(:group, :private, parent: internal_subgroup) }
    let_it_be(:private_subgroup_2) { create(:group, :private, parent: private_subgroup_1) }
    let_it_be(:shared_with_group) { create(:group, :private) }

    let_it_be(:user) { create(:user) }
    let(:groups) { described_class.where(id: [public_group.id, internal_subgroup.id, private_subgroup_1.id, private_subgroup_2.id]) }
    let(:params) { { same_root: true } }
    let(:shared_group_access) { GroupMember::GUEST }

    before do
      create(:group_group_link, { shared_with_group: shared_with_group,
                                  shared_group: private_subgroup_1,
                                  group_access: shared_group_access })
    end

    subject do
      described_class.groups_user_can(groups, user, action, **params)
    end

    shared_examples 'confidential group access permission' do
      context 'when user is guest' do
        before_all do
          private_subgroup_1.add_guest(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [] }
        end
      end

      context 'when user is planner' do
        before_all do
          private_subgroup_1.add_planner(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [private_subgroup_1, private_subgroup_2] }
        end
      end

      context 'when user is planner via shared group' do
        let(:shared_group_access) { GroupMember::PLANNER }

        before do
          shared_with_group.add_planner(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [private_subgroup_1, private_subgroup_2] }
        end
      end

      context 'when user is member of a project in the hierarchy' do
        let_it_be(:private_subgroup_with_project) { create(:group, :private, parent: public_group) }
        let_it_be(:project) { create(:project, group: private_subgroup_with_project) }

        let_it_be(:user) { create(:user) }
        let(:groups) { described_class.where(id: [private_subgroup_with_project, public_group.id, internal_subgroup.id, private_subgroup_1.id, private_subgroup_2.id]) }

        before_all do
          project.add_developer(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [] }
        end
      end
    end

    shared_examples 'non-confidential group access permission' do
      context 'when user has minimal access to group' do
        before_all do
          public_group.add_member(user, Gitlab::Access::MINIMAL_ACCESS)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [public_group, internal_subgroup] }
        end
      end

      context 'when user is a group member' do
        before_all do
          public_group.add_guest(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [public_group, internal_subgroup, private_subgroup_1, private_subgroup_2] }
        end
      end

      context 'when user is not member of any group' do
        it_behaves_like 'a filter for permissioned groups' do
          let(:user) { create(:user) }
          let(:expected_groups) { [public_group, internal_subgroup] }
        end
      end

      context 'when user has membership from a group share' do
        let_it_be(:user) { create(:user) }

        before_all do
          shared_with_group.add_guest(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [public_group, internal_subgroup, private_subgroup_1, private_subgroup_2] }
        end
      end

      context 'when user is member of a project in the hierarchy' do
        let_it_be(:private_subgroup_with_project) { create(:group, :private, parent: public_group) }
        let_it_be(:project) { create(:project, group: private_subgroup_with_project) }

        let_it_be(:user) { create(:user) }
        let(:groups) { described_class.where(id: [private_subgroup_with_project, public_group.id, internal_subgroup.id, private_subgroup_1.id, private_subgroup_2.id]) }

        before_all do
          project.add_developer(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [public_group, internal_subgroup, private_subgroup_with_project] }
        end
      end

      context 'when user is member of a child group that has a project' do
        let_it_be(:project) { create(:project, group: private_subgroup_2) }

        before_all do
          private_subgroup_2.add_guest(user)
        end

        it_behaves_like 'a filter for permissioned groups' do
          let(:expected_groups) { [public_group, internal_subgroup, private_subgroup_1, private_subgroup_2] }
        end
      end
    end

    shared_examples 'a filter for permissioned groups' do
      context 'with epics enabled' do
        before do
          stub_licensed_features(epics: true)
        end

        context 'when groups array is empty' do
          let(:groups) { [] }

          it 'does not use filter optimization' do
            expect(described_class).not_to receive(:filter_groups_user_can)

            expect(subject).to be_empty
          end
        end

        it 'uses filter optmization to return groups with access' do
          expect(described_class).not_to receive(:filter_groups_user_can)

          expect(subject).to match_array(expected_groups)
        end

        context 'when same_root is false' do
          let(:params) { { same_root: false } }

          it 'does not use filter optimization' do
            expect(described_class).not_to receive(:filter_groups_user_can)

            expect(subject).to match_array(expected_groups)
          end
        end
      end

      context 'with epics disabled' do
        before do
          stub_licensed_features(epics: false)
        end

        it 'returns an empty list' do
          expect(subject).to be_empty
        end
      end
    end

    context 'for :read_epic permission' do
      let(:action) { :read_epic }

      it_behaves_like 'non-confidential group access permission'
    end

    context 'for :read_work_item permission' do
      let(:action) { :read_work_item }

      it_behaves_like 'non-confidential group access permission'
    end

    context 'for :read_confidential_epic permission' do
      let(:action) { :read_confidential_epic }

      it_behaves_like 'confidential group access permission'
    end

    context 'for :read_confidential_issues permission' do
      let(:action) { :read_confidential_issues }

      it_behaves_like 'confidential group access permission'
    end

    context 'when filtering optimization is used' do
      let(:action) { :read_epic }

      before do
        stub_licensed_features(epics: true)
        allow(Namespace).to receive(:traversal_ids_type).and_return('integer[]')
      end

      it 'casts every traversal_ids array lookup to the column type' do
        sql = subject.to_sql

        expect(sql.scan('traversal_ids && ARRAY(').size).to eq(2)
        expect(sql.scan(')::integer[]').size).to eq(2)
      end
    end

    context 'when action is not allowed to use filtering optmization' do
      before_all do
        private_subgroup_1.add_reporter(user)
      end

      where(:action) do
        %i[
          read_group_activity
          read_group_issues
          read_group_boards
          read_group_labels
          read_group_milestones
          read_group_merge_requests
          read_group_build_report_results
        ]
      end

      with_them do
        it 'returns groups without using filter optimization' do
          expect(described_class).not_to receive(:filter_groups_user_can)

          expect(subject).to match_array([public_group, internal_subgroup, private_subgroup_1, private_subgroup_2])
        end
      end
    end

    context 'getting group root ancestor' do
      before_all do
        public_group.add_reporter(user)
      end

      shared_examples 'group root ancestor' do
        it 'does not exceed SQL queries count' do
          groups = described_class.where(id: private_subgroup_1)
          control = ActiveRecord::QueryRecorder.new do
            described_class.groups_user_can(groups, user, :read_epic, **params)
          end

          groups = described_class.where(id: [private_subgroup_1, private_subgroup_2])
          expect { described_class.groups_user_can(groups, user, :read_epic, **params) }
            .not_to exceed_query_limit(control).with_threshold(extra_query_count)
        end
      end

      context 'when same_root is false' do
        let(:params) { { same_root: false } }

        # extra 6 queries:
        # * getting root_ancestor
        # * getting root ancestor's saml_provider
        # * check if group has projects
        # * max_member_access_for_user_from_shared_groups
        # * max_member_access_for_user
        # * self_and_ancestors_ids
        it_behaves_like 'group root ancestor' do
          let(:extra_query_count) { 6 }
        end
      end

      context 'when same_root is true' do
        let(:params) { { same_root: true } }

        # avoids 2 queries from the list above:
        # * getting root ancestor
        # * getting root ancestor's saml_provider
        it_behaves_like 'group root ancestor' do
          let(:extra_query_count) { 4 }
        end
      end
    end
  end

  describe '.preload_root_saml_providers' do
    let_it_be(:group1) { create(:group, saml_provider: create(:saml_provider)) }
    let_it_be(:group2) { create(:group, saml_provider: create(:saml_provider)) }
    let_it_be(:subgroup1) do
      create(:group, :private, parent: group1).tap do |group|
        group.association(:parent).reset
      end
    end

    let_it_be(:subgroup2) do
      create(:group, :private, parent: group2).tap do |group|
        group.association(:parent).reset
      end
    end

    let(:groups_to_load) { described_class.where(id: [subgroup1.id, subgroup2.id]) }

    it 'sets root_saml_provider for given groups' do
      # Verify that `parent` is not loaded to prevent skipping the query
      # in Namespaces::Traversal::Linear#root_ancestor
      expect(subgroup1.association(:parent)).not_to be_loaded
      expect(subgroup2.association(:parent)).not_to be_loaded

      described_class.preload_root_saml_providers(groups_to_load)

      expect { groups_to_load.map(&:root_saml_provider) }.not_to exceed_query_limit(0)
      expect(subgroup1.root_saml_provider).to eq(group1.saml_provider)
      expect(subgroup2.root_saml_provider).to eq(group2.saml_provider)
    end
  end

  describe '#vulnerabilities' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:group_project) { create(:project, namespace: group) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }
    let_it_be(:archived_project) { create(:project, :archived, namespace: group) }
    let_it_be(:deleted_project) { create(:project, pending_delete: true, namespace: group) }
    let_it_be(:group_vulnerability) { create(:vulnerability_read, project: group_project).vulnerability }
    let_it_be(:subgroup_vulnerability) { create(:vulnerability_read, project: subgroup_project).vulnerability }
    let_it_be(:archived_vulnerability) { create(:vulnerability_read, project: archived_project).vulnerability }
    let_it_be(:deleted_vulnerability) { create(:vulnerability_read, project: deleted_project).vulnerability }

    subject { group.vulnerabilities }

    it 'returns vulnerabilities for all non-archived projects in the group and its subgroups' do
      is_expected.to contain_exactly(group_vulnerability, subgroup_vulnerability, deleted_vulnerability)
    end
  end

  describe '#vulnerability_reads' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:group_project) { create(:project, namespace: root_group) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }
    let_it_be(:archived_project) { create(:project, :archived, namespace: root_group) }
    let_it_be(:group_vulnerability_read) { create(:vulnerability_read, project: group_project) }
    let_it_be(:subgroup_vulnerability_read) { create(:vulnerability_read, project: subgroup_project) }
    let_it_be(:archived_vulnerability_read) { create(:vulnerability_read, project: archived_project) }

    let(:expected_vulnerability_reads) do
      [group_vulnerability_read, subgroup_vulnerability_read, archived_vulnerability_read]
    end

    subject { root_group.vulnerability_reads }

    it 'returns vulnerabilities for projects in the group and its subgroups' do
      is_expected.to match_array(expected_vulnerability_reads)
    end
  end

  describe 'Elasticsearch indexing on create' do
    let_it_be(:root_group) { create(:group) }

    before do
      stub_ee_application_setting(elasticsearch_indexing: true, elasticsearch_limit_indexing: true)
      create(:elasticsearch_indexed_namespace, namespace: root_group)
      ::Search::Elastic::ElasticsearchEnabledCache.delete(:namespace)
    end

    # traversal_ids are still empty while after_create_commit callbacks run, so reading
    # them directly left every new subgroup out of the index on GitLab.com.
    it 'tracks a subgroup indexed through its parent' do
      tracked = []
      allow(::Elastic::ProcessBookkeepingService).to receive(:track!) { |*items| tracked.concat(items) }

      subgroup = create(:group, parent: root_group)

      expect(tracked).to include(subgroup)
    end

    it 'does not track a group outside any indexed namespace' do
      tracked = []
      allow(::Elastic::ProcessBookkeepingService).to receive(:track!) { |*items| tracked.concat(items) }

      unindexed_group = create(:group)

      expect(tracked).not_to include(unindexed_group)
    end
  end

  describe '#vulnerability_scanners' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:unrelated_group) { create(:group) }

    let_it_be(:group_project) { create(:project, namespace: group) }
    let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }
    let_it_be(:archived_project) { create(:project, :archived, namespace: group) }
    let_it_be(:deleted_project) { create(:project, pending_delete: true, namespace: group) }
    let_it_be(:unrelated_project) { create(:project, namespace: unrelated_group) }

    let_it_be(:group_vulnerability_scanner) { create(:vulnerabilities_scanner, project: group_project) }
    let_it_be(:subgroup_vulnerability_scanner) { create(:vulnerabilities_scanner, project: subgroup_project) }
    let_it_be(:archived_vulnerability_scanner) { create(:vulnerabilities_scanner, project: archived_project) }
    let_it_be(:deleted_vulnerability_scanner) { create(:vulnerabilities_scanner, project: deleted_project) }
    let_it_be(:unrelated_vulnerability_scanner) { create(:vulnerabilities_scanner, project: unrelated_project) }

    let_it_be(:group_vulnerability_statistic) { create(:vulnerability_statistic, project: group_project) }
    let_it_be(:subgroup_vulnerability_statistic) { create(:vulnerability_statistic, project: subgroup_project) }
    let_it_be(:archived_vulnerability_statistic) { create(:vulnerability_statistic, project: archived_project) }
    let_it_be(:deleted_vulnerability_statistic) { create(:vulnerability_statistic, project: deleted_project) }
    let_it_be(:unrelated_vulnerability_statistic) { create(:vulnerability_statistic, project: unrelated_project) }

    subject { group.vulnerability_scanners }

    it 'returns vulnerability scanners for all non-archived projects in the group and its subgroups' do
      is_expected.to include(group_vulnerability_scanner, subgroup_vulnerability_scanner, deleted_vulnerability_scanner)
      is_expected.not_to include(archived_vulnerability_scanner, unrelated_vulnerability_scanner)
    end
  end

  describe '#vulnerability_historical_statistics' do
    let_it_be(:date_1) { Date.new(2020, 8, 10) }
    let_it_be(:root_group) { create(:group) }
    let_it_be(:group) { create(:group, parent: root_group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:root_vulnerability_namespace_historical_statistic) do
      create(:vulnerability_namespace_historical_statistic, namespace: root_group, date: date_1,
        traversal_ids: root_group.traversal_ids)
    end

    let_it_be(:group_vulnerability_namespace_historical_statistic) do
      create(:vulnerability_namespace_historical_statistic, namespace: group, date: date_1,
        traversal_ids: group.traversal_ids)
    end

    let_it_be(:sub_group_vulnerability_namespace_historical_statistic) do
      create(:vulnerability_namespace_historical_statistic, namespace: sub_group, date: date_1,
        traversal_ids: sub_group.traversal_ids)
    end

    subject do
      root_group.vulnerability_historical_statistics
    end

    it 'returns vulnerability namespace historical statistics for the group and its subgroup' do
      is_expected.to contain_exactly(root_vulnerability_namespace_historical_statistic,
        group_vulnerability_namespace_historical_statistic, sub_group_vulnerability_namespace_historical_statistic)
    end
  end

  describe '#mark_ldap_sync_as_failed' do
    it 'sets the state to failed' do
      group.start_ldap_sync

      group.mark_ldap_sync_as_failed('Error')

      expect(group).to be_ldap_sync_failed
    end

    it 'sets the error message' do
      group.start_ldap_sync

      group.mark_ldap_sync_as_failed('Something went wrong')

      expect(group.ldap_sync_error).to eq('Something went wrong')
    end

    it 'is graceful when current state is not valid for the fail transition' do
      expect(group).to be_ldap_sync_ready
      expect { group.mark_ldap_sync_as_failed('Error') }.not_to raise_error
    end
  end

  describe '#repository_size_limit column' do
    it 'support values up to 8 exabytes' do
      group = create(:group)
      group.update_column(:repository_size_limit, 8.exabytes - 1)

      group.reload

      expect(group.repository_size_limit).to eql(8.exabytes - 1)
    end
  end

  describe '#file_template_project' do
    before do
      stub_licensed_features(custom_file_templates_for_namespace: true)
    end

    it { expect(group.private_methods).to include(:file_template_project) }

    context 'validation' do
      let(:project) { create(:project, namespace: group) }

      it 'is cleared if invalid' do
        invalid_project = create(:project)

        setting = group.build_namespace_template_setting(file_template_project_id: invalid_project.id)

        expect(group).to be_valid
        expect(setting.file_template_project_id).to be_nil
      end

      it 'is permitted if valid' do
        valid_project = create(:project, namespace: group)

        setting = group.build_namespace_template_setting(file_template_project_id: valid_project.id)

        expect(group).to be_valid
        expect(setting.file_template_project_id).to eq(valid_project.id)
      end
    end
  end

  describe '#ip_restriction_ranges' do
    context 'group with no associated ip_restriction records' do
      it 'returns nil' do
        expect(group.ip_restriction_ranges).to be_nil
      end
    end

    context 'group with associated ip_restriction records' do
      let(:ranges) { ['192.168.0.0/24', '10.0.0.0/8'] }

      before do
        ranges.each do |range|
          create(:ip_restriction, group: group, range: range)
        end
      end

      it 'returns a comma separated string of ranges of its ip_restriction records' do
        expect(group.ip_restriction_ranges.split(',')).to match_array(ranges)
      end
    end
  end

  describe '#root_ancestor_ip_restrictions' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:ip_restriction) { create(:ip_restriction, group: root_group) }

    it 'returns the ip restrictions configured for the root group' do
      nested_group = create(:group, parent: root_group)
      deep_nested_group = create(:group, parent: nested_group)
      very_deep_nested_group = create(:group, parent: deep_nested_group)

      expect(root_group.root_ancestor_ip_restrictions).to contain_exactly(ip_restriction)
      expect(nested_group.root_ancestor_ip_restrictions).to contain_exactly(ip_restriction)
      expect(deep_nested_group.root_ancestor_ip_restrictions).to contain_exactly(ip_restriction)
      expect(very_deep_nested_group.root_ancestor_ip_restrictions).to contain_exactly(ip_restriction)
    end
  end

  describe '#allowed_email_domains_list' do
    subject { group.allowed_email_domains_list }

    context 'group with no associated allowed_email_domains records' do
      it 'returns nil' do
        expect(subject).to be_nil
      end
    end

    context 'group with associated allowed_email_domains records' do
      let(:domains) { ['acme.com', 'twitter.com'] }

      before do
        domains.each do |domain|
          create(:allowed_email_domain, group: group, domain: domain)
        end
      end

      it 'returns a comma separated string of domains of its allowed_email_domains records' do
        expect(subject).to eq(domains.join(","))
      end
    end
  end

  describe '#root_ancestor_allowed_email_domains' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:allowed_email_domain) { create(:allowed_email_domain, group: root_group) }

    it 'returns the email domain restrictions configured for the root group' do
      nested_group = create(:group, parent: root_group)
      deep_nested_group = create(:group, parent: nested_group)
      very_deep_nested_group = create(:group, parent: deep_nested_group)

      expect(root_group.root_ancestor_allowed_email_domains).to contain_exactly(allowed_email_domain)
      expect(nested_group.root_ancestor_allowed_email_domains).to contain_exactly(allowed_email_domain)
      expect(deep_nested_group.root_ancestor_allowed_email_domains).to contain_exactly(allowed_email_domain)
      expect(very_deep_nested_group.root_ancestor_allowed_email_domains).to contain_exactly(allowed_email_domain)
    end
  end

  describe '#owner_of_email?', :saas do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:project1) { create(:project, group: group) }
    let_it_be(:project2) { create(:project, group: subgroup) }

    let_it_be_with_reload(:verified_domain) { create(:pages_domain, project: project1) }
    let_it_be(:unverified_domain) { create(:pages_domain, :unverified, project: project2) }

    let(:email_with_verified_domain) { "example@#{verified_domain.domain}" }
    let(:email_with_unverified_domain) { "example@#{unverified_domain.domain}" }
    let(:email_with_unverified_subdomain) { "example@subdomain.#{verified_domain.domain}" }

    context 'when domain_verification feature is licensed' do
      before do
        stub_licensed_features(domain_verification: true)
      end

      it 'returns true for email with verified domain' do
        expect(group.owner_of_email?(email_with_verified_domain)).to be(true)
      end

      it 'returns false for email with unverified domain' do
        expect(group.owner_of_email?(email_with_unverified_domain)).to be(false)
      end

      it 'returns false for email with unverified subdomain of verified domain' do
        expect(group.owner_of_email?(email_with_unverified_subdomain)).to be(false)
      end

      it 'ignores case sensitivity' do
        verified_domain.update!(domain: verified_domain.domain.capitalize)

        expect(group.owner_of_email?(email_with_verified_domain.upcase)).to be(true)
      end

      it 'returns false when the receiver is subgroup' do
        expect(subgroup.owner_of_email?(email_with_verified_domain)).to be(false)
      end

      it 'returns false when email format is invalid' do
        expect(group.owner_of_email?('invalid_email_format')).to be(false)
      end

      it 'returns false when email format is invalid with spaces' do
        expect(group.owner_of_email?('invalid email format')).to be(false)
      end

      it 'returns false when email is nil' do
        expect(group.owner_of_email?(nil)).to be(false)
      end
    end

    context 'when domain_verification feature is not licensed' do
      before do
        stub_licensed_features(domain_verification: false)
      end

      it 'returns false for email with verified domain' do
        expect(group.owner_of_email?(email_with_verified_domain)).to be(false)
      end
    end
  end

  describe '#predefined_push_rule' do
    context 'group with no associated push_rules record' do
      let!(:sample) { create(:organization_push_rule, organization: group.organization) }

      it 'returns instance push rule' do
        expect(group.predefined_push_rule).to eq(sample)
      end
    end

    context 'group with associated push_rules record' do
      context 'with group_push_rule associated' do
        let!(:group_push_rule) { create(:group_push_rule, group: group) }

        it 'returns group_push_rule' do
          expect(group.predefined_push_rule).to eq(group_push_rule)
        end
      end

      context 'with group push rule from ancestor' do
        let!(:group_push_rule) { create(:group_push_rule, group: group) }
        let(:subgroup_1) { create(:group, parent: group) }
        let(:subgroup_1_1) { create(:group, parent: subgroup_1) }

        it 'returns group push rule from closest ancestor' do
          expect(subgroup_1_1.predefined_push_rule).to eq(group_push_rule)
        end
      end
    end

    context 'there are no push rules' do
      it 'returns nil' do
        expect(group.predefined_push_rule).to be_nil
      end
    end
  end

  describe '#checked_file_template_project' do
    let(:valid_project) { create(:project, namespace: group) }

    subject { group.checked_file_template_project }

    context 'licensed' do
      before do
        stub_licensed_features(custom_file_templates_for_namespace: true)
      end

      it 'returns nil for an invalid project' do
        group.file_template_project = create(:project)

        is_expected.to be_nil
      end

      it 'returns a valid project' do
        group.file_template_project = valid_project

        is_expected.to eq(valid_project)
      end
    end

    context 'unlicensed' do
      before do
        stub_licensed_features(custom_file_templates_for_namespace: false)
      end

      it 'returns nil for a valid project' do
        group.file_template_project = valid_project

        is_expected.to be_nil
      end
    end
  end

  describe '#checked_file_template_project_id' do
    let(:valid_project) { create(:project, namespace: group) }

    subject { group.checked_file_template_project_id }

    context 'licensed' do
      before do
        stub_licensed_features(custom_file_templates_for_namespace: true)
      end

      it 'returns nil for an invalid project' do
        group.file_template_project = create(:project)

        is_expected.to be_nil
      end

      it 'returns the ID for a valid project' do
        group.file_template_project = valid_project

        is_expected.to eq(valid_project.id)
      end

      context 'unlicensed' do
        before do
          stub_licensed_features(custom_file_templates_for_namespace: false)
        end

        it 'returns nil for a valid project' do
          group.file_template_project = valid_project

          is_expected.to be_nil
        end
      end
    end
  end

  describe '#group_project_template_available?' do
    subject { group.group_project_template_available? }

    context 'licensed' do
      before do
        stub_licensed_features(group_project_templates: true)
      end

      it 'returns true for licensed instance' do
        is_expected.to be true
      end

      context 'when in need of checking plan', :saas do
        before do
          allow(Gitlab::CurrentSettings.current_application_settings)
            .to receive(:should_check_namespace_plan?).and_return(true)
        end

        it 'returns true for groups in proper plan' do
          create(:gitlab_subscription, :ultimate, namespace: group)

          is_expected.to be true
        end

        it 'returns false for groups with group template already set but not in proper plan' do
          create(:namespace_template_setting, namespace: group,
            custom_project_templates_group_id: create(:group, parent: group).id)
          group.reload

          is_expected.to be false
        end
      end

      context 'unlicensed' do
        before do
          stub_licensed_features(group_project_templates: false)
        end

        it 'returns false for unlicensed instance' do
          is_expected.to be false
        end
      end
    end
  end

  describe '#built_in_project_templates_enabled_available?' do
    subject { group.built_in_project_templates_enabled_available? }

    context 'on GitLab.com', :saas do
      before do
        stub_licensed_features(built_in_project_templates_enabled: true)
        stub_application_setting_on_object(group, should_check_namespace_plan: true)
      end

      context 'on a proper plan' do
        before do
          create(:gitlab_subscription, :premium, namespace: group)
        end

        it 'returns true' do
          is_expected.to be true
        end
      end

      it 'returns false for groups not in a proper plan' do
        is_expected.to be false
      end

      context 'when the feature is unlicensed' do
        before do
          stub_licensed_features(built_in_project_templates_enabled: false)
        end

        it 'returns false' do
          create(:gitlab_subscription, :premium, namespace: group)

          is_expected.to be false
        end
      end
    end

    context 'on self-managed' do
      context 'when the feature is licensed' do
        before do
          stub_licensed_features(built_in_project_templates_enabled: true)
        end

        it 'returns true' do
          is_expected.to be true
        end
      end

      context 'when the feature is unlicensed' do
        before do
          stub_licensed_features(built_in_project_templates_enabled: false)
        end

        it 'returns false' do
          is_expected.to be false
        end
      end
    end
  end

  describe '#allow_built_in_project_templates?' do
    using RSpec::Parameterized::TableSyntax

    subject(:allow_built_in) { group.allow_built_in_project_templates? }

    where(:available, :templates_enabled, :expected) do
      true  | true  | true
      true  | false | false
      false | false | true
      false | true  | true
    end

    with_them do
      before do
        allow(group).to receive_messages(built_in_project_templates_enabled_available?: available,
          built_in_project_templates_enabled: templates_enabled)
      end

      it { is_expected.to eq(expected) }
    end
  end

  describe '#scoped_variables_available?' do
    let_it_be(:group) { create(:group) }

    subject { group.scoped_variables_available? }

    before do
      stub_licensed_features(group_scoped_ci_variables: feature_available)
    end

    context 'licensed feature is available' do
      let(:feature_available) { true }

      it { is_expected.to be true }
    end

    context 'licensed feature is not available' do
      let(:feature_available) { false }

      it { is_expected.to be false }
    end
  end

  describe '#minimal_access_role_allowed?' do
    let_it_be(:group) { create(:group) }

    subject { group.minimal_access_role_allowed? }

    context 'licensed' do
      before do
        stub_licensed_features(minimal_access_role: true)
      end

      it 'returns true for licensed instance' do
        is_expected.to be true
      end

      it 'returns false for subgroup in licensed instance' do
        expect(create(:group, parent: group).minimal_access_role_allowed?).to be false
      end
    end

    context 'unlicensed' do
      before do
        stub_licensed_features(minimal_access_role: false)
      end

      it 'returns false unlicensed instance' do
        is_expected.to be false
      end
    end
  end

  describe '#member?' do
    let(:group) { create(:group) }
    let(:user) { create(:user) }

    subject { group.member?(user) }

    before do
      create(:group_member, :minimal_access, user: user, source: group) if user
    end

    context 'with `minimal_access_role` not licensed' do
      it { is_expected.to be_falsey }
    end

    context 'with `minimal_access_role` licensed' do
      before do
        stub_licensed_features(minimal_access_role: true)
      end

      context 'when group is a subgroup' do
        let(:group) { create(:group, parent: create(:group)) }

        it { is_expected.to be_falsey }
      end

      context 'when group is a top-level group' do
        it { is_expected.to be_truthy }

        it 'accepts higher level as argument' do
          expect(group.member?(user, ::Gitlab::Access::DEVELOPER)).to be_falsey
        end
      end

      context 'with anonymous user' do
        let(:user) { nil }

        it { is_expected.to be_falsey }
      end

      shared_context 'shared group context' do
        let_it_be(:shared_group) { create(:group) }
        let_it_be(:member_shared) { create(:user) }

        before_all do
          shared_group.add_developer(member_shared)
        end

        before do
          create(:group_group_link, shared_group: group, shared_with_group: shared_group)
        end
      end

      context 'in shared group' do
        include_context 'shared group context'

        it 'returns true for shared group member' do
          expect(group.member?(member_shared)).to be_truthy
        end

        it 'returns true with developer as min_access_level param' do
          expect(group.member?(member_shared, Gitlab::Access::DEVELOPER)).to be_truthy
        end

        it 'returns false with maintainer as min_access_level param' do
          expect(group.member?(member_shared, Gitlab::Access::MAINTAINER)).to be_falsey
        end
      end
    end
  end

  describe '#members_with_descendants_including_minimal_access' do
    let_it_be(:group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:developer) { create(:user) }
    let_it_be(:minimal_access_user) { create(:user) }

    before_all do
      group.add_developer(developer)
      create(:group_member, :minimal_access, user: minimal_access_user, source: group)
    end

    before do
      stub_licensed_features(minimal_access_role: true)
    end

    it 'includes minimal access members' do
      members = group.members_with_descendants_including_minimal_access

      expect(members.map(&:user_id)).to include(minimal_access_user.id)
    end

    it 'includes regular members' do
      members = group.members_with_descendants_including_minimal_access

      expect(members.map(&:user_id)).to include(developer.id)
    end

    it 'excludes invited and requested members' do
      create(:group_member, :invited, group: group)
      create(:group_member, :access_request, group: group)

      member_user_ids = group.members_with_descendants_including_minimal_access.map(&:user_id)

      expect(member_user_ids).to contain_exactly(developer.id, minimal_access_user.id)
    end
  end

  shared_context 'for billable users setup' do
    let_it_be_with_refind(:group) { create(:group_with_plan, plan: :free_plan) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:group_developer) { group.add_developer(create(:user)).user }
    let_it_be(:project_developer) { project.add_developer(create(:user)).user }
    let_it_be(:group_guest) { group.add_guest(create(:user)).user }
    let_it_be(:project_guest) { project.add_guest(create(:user)).user }
    let_it_be(:invited_group) { create(:group) }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)).user }
    let_it_be(:banned_group_user) { create(:group_member, :banned, :developer, source: group).user }
    let_it_be(:banned_project_user) { create(:project_member, :banned, :developer, source: project).user }

    before_all do
      group.add_maintainer(create(:user, :project_bot))
      project.add_maintainer(create(:user, :project_bot))
      create(:group_group_link, { shared_with_group: invited_group, shared_group: group })
      create(:project_group_link, project: project, group: invited_group)
    end
  end

  describe '#billed_user_ids', :saas do
    include_context 'for billable users setup'

    subject(:billed_user_ids) { group.billed_user_ids }

    context 'with guests' do
      it 'includes distinct active users' do
        expect(billed_user_ids[:user_ids]).to match_array([
          group_guest.id,
          project_guest.id,
          group_developer.id,
          project_developer.id,
          invited_developer.id
        ])
        expect(billed_user_ids[:group_member_user_ids]).to match_array([group_guest.id, group_developer.id])
        expect(billed_user_ids[:project_member_user_ids]).to match_array([project_guest.id, project_developer.id])
        expect(billed_user_ids[:shared_group_user_ids]).to match_array([invited_developer.id])
        expect(billed_user_ids[:shared_project_user_ids]).to match_array([invited_developer.id])
      end

      it 'excludes banned members' do
        expect(billed_user_ids[:user_ids]).to exclude(banned_group_user.id, banned_project_user.id)
        expect(billed_user_ids[:group_member_user_ids]).to exclude(banned_group_user.id)
        expect(billed_user_ids[:project_member_user_ids]).to exclude(banned_project_user.id)
      end
    end

    context 'without guests' do
      before do
        group.gitlab_subscription.update!(
          hosted_plan: ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'ultimate')
        )
      end

      it 'includes distinct active users' do
        expect(billed_user_ids[:user_ids])
          .to match_array([group_developer.id, project_developer.id, invited_developer.id])
        expect(billed_user_ids[:group_member_user_ids]).to match_array([group_developer.id])
        expect(billed_user_ids[:project_member_user_ids]).to match_array([project_developer.id])
        expect(billed_user_ids[:shared_group_user_ids]).to match_array([invited_developer.id])
        expect(billed_user_ids[:shared_project_user_ids]).to match_array([invited_developer.id])
      end
    end
  end

  describe '#billable_members_count', :saas do
    include_context 'for billable users setup'

    subject(:billable_members_count) { group.billable_members_count }

    context 'with guests' do
      it 'provides count of users' do
        expect(billable_members_count).to eq(5)
      end
    end

    context 'without guests' do
      before do
        group.gitlab_subscription.update!(
          hosted_plan: ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'ultimate')
        )
      end

      it 'provides count of users' do
        expect(billable_members_count).to eq(3)
      end
    end
  end

  describe '#billed_group_users' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:sub_developer) { sub_group.add_developer(create(:user)).user }
    let_it_be(:guest) { group.add_guest(create(:user)).user }
    let_it_be(:developer) { group.add_developer(create(:user)).user }

    before_all do
      group.add_developer(create(:user, :blocked))
      group.add_maintainer(create(:user, :project_bot))
      group.add_maintainer(create(:user, :alert_bot))
      group.add_maintainer(create(:user, :support_bot))
      group.add_maintainer(create(:user, :visual_review_bot))
      group.add_maintainer(create(:user, :security_bot))
      group.add_maintainer(create(:user, :automation_bot))
      group.add_maintainer(create(:user, :admin_bot))
      create(:group_member, :developer)
      create(:project_member, :developer, source: create(:project, namespace: group))
      create(:group_member, :invited, :developer, source: group)
      create(:group_member, :awaiting, :developer, source: group)
      create(:group_member, :minimal_access, source: group)
      create(:group_member, :access_request, :developer, source: group)
    end

    context 'with guests' do
      it 'includes active users' do
        expect(group.billed_group_users).to match_array([developer, guest, sub_developer])
      end
    end

    context 'without guests' do
      it 'includes active users' do
        expect(group.billed_group_users(exclude_guests: true)).to match_array([developer, sub_developer])
      end
    end

    context 'with member roles' do
      let_it_be(:member_role_elevating) { create(:member_role, :billable, namespace: group) }
      let_it_be(:guest_with_role) { create(:group_member, :guest, source: group, member_role: member_role_elevating).user }

      it 'includes guests with elevating role assigned' do
        expect(group.billed_group_users(exclude_guests: true)).to match_array([developer, sub_developer, guest_with_role])
      end
    end

    context 'with banned members' do
      let_it_be(:banned) { create(:group_member, :banned, :developer, source: group).user }
      let_it_be(:sub_banned) { create(:group_member, :banned, :developer, source: sub_group).user }

      it 'excludes banned members' do
        expect(group.billed_group_users).to exclude(banned, sub_banned)
      end

      context 'when member is banned in one namespace but not another' do
        let_it_be(:another_group) { create(:group) }
        let_it_be(:banned) { create(:group_member, :banned, :developer, source: group).user }

        before_all do
          another_group.add_developer(banned)
        end

        it 'excludes banned member in the namespace it is banned in' do
          expect(group.billed_group_users).to exclude(banned)
        end

        it 'includes member in the namespace it isn\'t banned in' do
          expect(another_group.billed_group_users).to include(banned)
        end
      end
    end

    context 'with duplicate users across group hierarchies' do
      let_it_be(:another_sub_group) { create(:group, parent: group) }

      before_all do
        another_sub_group.add_developer(developer)
      end

      it 'returns distinct users even if they belong to multiple groups in the hierarchy' do
        expect(group.billed_group_users.count)
          .to eq(group.billed_group_users.distinct.count)
        expect(group.billed_group_users).to include(developer)
      end
    end
  end

  describe '#billed_group_members' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:sub_developer) { sub_group.add_developer(create(:user)) }
    let_it_be(:guest) { group.add_guest(create(:user)) }
    let_it_be(:developer) { group.add_developer(create(:user)) }

    before_all do
      create(:group_member, :developer)
      create(:project_member, :developer, source: create(:project, namespace: group))
      create(:group_member, :invited, :developer, source: group)
      create(:group_member, :awaiting, :developer, source: group)
      create(:group_member, :minimal_access, source: group)
      create(:group_member, :access_request, :developer, source: group)
    end

    context 'with guests' do
      it 'includes members' do
        expect(group.billed_group_members).to match_array([developer, guest, sub_developer])
      end
    end

    context 'without guests' do
      it 'includes members' do
        expect(group.billed_group_members(exclude_guests: true)).to match_array([developer, sub_developer])
      end
    end

    context 'with member roles' do
      let_it_be(:member_role_elevating) { create(:member_role, :guest, :admin_vulnerability, namespace: group) }
      let_it_be(:guest_with_role) { create(:group_member, :guest, source: group, member_role: member_role_elevating) }

      it 'includes guests with elevating role assigned' do
        expect(group.billed_group_members(exclude_guests: true))
          .to match_array([developer, sub_developer, guest_with_role])
      end
    end

    context 'with banned members' do
      let_it_be(:banned) { create(:group_member, :banned, :developer, source: group) }
      let_it_be(:sub_banned) { create(:group_member, :banned, :developer, source: sub_group) }

      it 'excludes banned members' do
        expect(group.billed_group_members).to exclude(banned, sub_banned)
      end

      context 'when member is banned in one namespace but not another' do
        let_it_be(:another_group) { create(:group) }
        let_it_be(:banned_user) { create(:group_member, :banned, :developer, source: group).user }

        before_all do
          another_group.add_developer(banned_user)
        end

        it 'excludes banned member in the namespace it is banned in' do
          expect(group.billed_group_members.map(&:user)).to exclude(banned_user)
        end

        it 'includes member in the namespace it isn\'t banned in' do
          expect(another_group.billed_group_members.map(&:user)).to include(banned_user)
        end
      end
    end
  end

  describe '#billed_project_users' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:sub_group_project) { create(:project, namespace: create(:group, parent: group)) }
    let_it_be(:sub_developer) { sub_group_project.add_developer(create(:user)).user }
    let_it_be(:guest) { project.add_guest(create(:user)).user }
    let_it_be(:developer) { project.add_developer(create(:user)).user }

    before_all do
      group.add_developer(create(:user))
      project.add_developer(create(:user, :blocked))
      project.add_maintainer(create(:user, :project_bot))
      project.add_maintainer(create(:user, :alert_bot))
      project.add_maintainer(create(:user, :support_bot))
      project.add_maintainer(create(:user, :visual_review_bot))
      project.add_maintainer(create(:user, :security_bot))
      project.add_maintainer(create(:user, :automation_bot))
      project.add_maintainer(create(:user, :admin_bot))
      create(:project_member, :developer)
      create(:project_member, :invited, :developer, source: project)
      create(:project_member, :awaiting, :developer, source: project)
      create(:project_member, :access_request, :developer, source: project)
    end

    context 'with guests' do
      it 'includes active users' do
        expect(group.billed_project_users).to match_array([developer, guest, sub_developer])
      end
    end

    context 'without guests' do
      it 'includes active users' do
        expect(group.billed_project_users(exclude_guests: true)).to match_array([developer, sub_developer])
      end
    end

    context 'with member roles' do
      let_it_be(:member_role_elevating) { create(:member_role, :guest, :admin_vulnerability, namespace: group) }
      let_it_be(:guest_with_role) { create(:project_member, :guest, source: project, member_role: member_role_elevating).user }

      it 'includes guests with elevating role assigned' do
        expect(group.billed_project_users(exclude_guests: true)).to match_array([developer, sub_developer, guest_with_role])
      end
    end

    context 'with banned members' do
      let_it_be(:banned) { create(:project_member, :banned, :developer, source: project).user }
      let_it_be(:sub_banned) { create(:project_member, :banned, :developer, source: sub_group_project).user }

      it 'excludes banned members' do
        expect(group.billed_project_users).to exclude(banned, sub_banned)
      end
    end

    context 'with duplicate users across projects' do
      let_it_be(:another_project) { create(:project, namespace: group) }

      before_all do
        another_project.add_developer(developer)
      end

      it 'returns distinct users even if they belong to multiple projects' do
        expect(group.billed_project_users.count)
          .to eq(group.billed_project_users.distinct.count)

        expect(group.billed_project_users).to include(developer)
      end
    end
  end

  describe '#billed_project_members' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:sub_group_project) { create(:project, namespace: create(:group, parent: group)) }
    let_it_be(:sub_developer) { sub_group_project.add_developer(create(:user)) }
    let_it_be(:guest) { project.add_guest(create(:user)) }
    let_it_be(:developer) { project.add_developer(create(:user)) }

    before_all do
      group.add_developer(create(:user))
      create(:project_member, :developer)
      create(:project_member, :invited, :developer, source: project)
      create(:project_member, :awaiting, :developer, source: project)
      create(:project_member, :access_request, :developer, source: project)
    end

    context 'with guests' do
      it 'includes members' do
        expect(group.billed_project_members).to match_array([developer, guest, sub_developer])
      end
    end

    context 'without guests' do
      it 'includes members' do
        expect(group.billed_project_members(exclude_guests: true)).to match_array([developer, sub_developer])
      end
    end

    context 'with member roles' do
      let_it_be(:member_role_elevating) { create(:member_role, :guest, :admin_vulnerability, namespace: group) }
      let_it_be(:guest_with_role) { create(:project_member, :guest, source: project, member_role: member_role_elevating) }

      it 'includes guests with elevating role assigned' do
        expect(group.billed_project_members(exclude_guests: true))
          .to match_array([developer, sub_developer, guest_with_role])
      end
    end

    context 'with banned members' do
      let_it_be(:banned_user) { create(:project_member, :banned, :developer, source: project).user }
      let_it_be(:sub_banned_user) { create(:project_member, :banned, :developer, source: sub_group_project).user }

      it 'excludes banned members' do
        expect(group.billed_project_members.map(&:user)).to exclude(banned_user, sub_banned_user)
      end
    end
  end

  describe '#billed_shared_group_users' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:ancestor_invited_group) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
    let_it_be(:invited_guest_group) { create(:group) }
    let_it_be(:sub_invited_group) { create(:group) }
    let_it_be(:sub_invited_developer) { sub_invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_guest) { invited_group.add_guest(create(:user)).user }
    let_it_be(:invited_guest_group_user) { invited_guest_group.add_developer(create(:user)).user }
    let_it_be(:ancestor_invited_developer) { ancestor_invited_group.add_developer(create(:user)).user }

    before_all do
      group.add_developer(create(:user))
      invited_group.add_developer(create(:user, :blocked))
      invited_group.add_maintainer(create(:user, :project_bot))
      invited_group.add_maintainer(create(:user, :alert_bot))
      invited_group.add_maintainer(create(:user, :support_bot))
      invited_group.add_maintainer(create(:user, :visual_review_bot))
      invited_group.add_maintainer(create(:user, :security_bot))
      invited_group.add_maintainer(create(:user, :automation_bot))
      invited_group.add_maintainer(create(:user, :admin_bot))
      create(:group_member, :invited, :developer, source: invited_group)
      create(:group_member, :awaiting, :developer, source: invited_group)
      create(:group_member, :minimal_access, source: invited_group)
      create(:group_member, :access_request, :developer, source: invited_group)
      create(:group_group_link, { shared_with_group: sub_invited_group, shared_group: sub_group })
      create(:group_group_link, { shared_with_group: invited_group, shared_group: group })
      create(:group_group_link, :guest, { shared_with_group: invited_guest_group, shared_group: group })
    end

    context 'with guests' do
      it 'includes active users from the other group' do
        expect(group.billed_shared_group_users)
          .to match_array([
            invited_guest,
            invited_developer,
            invited_guest_group_user,
            ancestor_invited_developer,
            sub_invited_developer
          ])
      end
    end

    context 'without guests' do
      it 'includes active users from the other group' do
        expect(group.billed_shared_group_users(exclude_guests: true))
          .to match_array([invited_developer, ancestor_invited_developer, sub_invited_developer])
      end
    end

    context 'with banned members' do
      let_it_be(:banned) { create(:group_member, :banned, :developer, source: group).user }
      let_it_be(:banned_invited_developer) { create(:group_member, :banned, :developer, source: invited_group).user }
      let_it_be(:sub_banned_invited_developer) { create(:group_member, :banned, :developer, source: sub_invited_group).user }

      it 'includes members that are banned in invited group' do
        # currently, if user is banned from "invited_group", they still has access to the linked "group"
        # hence, they are counted as a billable member
        # TODO: https://gitlab.com/gitlab-org/modelops/anti-abuse/team-tasks/-/issues/314
        expect(group.billed_shared_group_users).to include(banned_invited_developer, sub_banned_invited_developer)
      end

      it 'excludes members that are banned in group' do
        expect(group.billed_shared_group_users).to exclude(banned)
      end
    end

    context 'with duplicate users across shared groups' do
      let_it_be(:another_shared_group) { create(:group) }

      before_all do
        another_shared_group.add_developer(invited_developer)
        create(:group_group_link, { shared_with_group: another_shared_group, shared_group: group })
      end

      it 'returns distinct users even if they belong to multiple shared groups' do
        expect(group.billed_shared_group_users.count)
          .to eq(group.billed_shared_group_users.distinct.count)

        expect(group.billed_shared_group_users).to include(invited_developer)
      end
    end
  end

  describe '#billed_shared_group_members' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:ancestor_invited_group) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
    let_it_be(:invited_guest_group) { create(:group) }
    let_it_be(:sub_invited_group) { create(:group) }
    let_it_be(:sub_invited_developer) { sub_invited_group.add_developer(create(:user)) }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)) }
    let_it_be(:invited_guest) { invited_group.add_guest(create(:user)) }
    let_it_be(:invited_guest_group_user) { invited_guest_group.add_developer(create(:user)) }
    let_it_be(:ancestor_invited_developer) { ancestor_invited_group.add_developer(create(:user)) }

    before_all do
      group.add_developer(create(:user))
      create(:group_member, :invited, :developer, source: invited_group)
      create(:group_member, :awaiting, :developer, source: invited_group)
      create(:group_member, :minimal_access, source: invited_group)
      create(:group_member, :access_request, :developer, source: invited_group)
      create(:group_group_link, { shared_with_group: sub_invited_group, shared_group: sub_group })
      create(:group_group_link, { shared_with_group: invited_group, shared_group: group })
      create(:group_group_link, :guest, { shared_with_group: invited_guest_group, shared_group: group })
    end

    context 'with guests' do
      it 'includes members from the other group' do
        expect(group.billed_shared_group_members)
          .to match_array([
            invited_guest,
            invited_developer,
            invited_guest_group_user,
            ancestor_invited_developer,
            sub_invited_developer
          ])
      end
    end

    context 'without guests' do
      it 'includes members from the other group' do
        expect(group.billed_shared_group_members(exclude_guests: true))
          .to match_array([invited_developer, ancestor_invited_developer, sub_invited_developer])
      end
    end

    context 'with banned members' do
      let_it_be(:banned_user) { create(:group_member, :banned, :developer, source: group).user }
      let_it_be(:banned_invited_developer) { create(:group_member, :banned, :developer, source: invited_group).user }
      let_it_be(:sub_banned_invited_developer) do
        create(:group_member, :banned, :developer, source: sub_invited_group).user
      end

      it 'includes members that are banned in invited group' do
        # currently, if user is banned from "invited_group", they still has access to the linked "group"
        # hence, they are counted as a billable member
        # TODO: https://gitlab.com/gitlab-org/modelops/anti-abuse/team-tasks/-/issues/314
        expect(group.billed_shared_group_members.map(&:user))
          .to include(banned_invited_developer, sub_banned_invited_developer)
      end

      it 'excludes members that are banned in group' do
        expect(group.billed_shared_group_members.map(&:user)).to exclude(banned_user)
      end
    end

    context 'with member roles' do
      let_it_be(:group) { create(:group) }
      let_it_be(:invited_group) { create(:group) }

      let_it_be(:guest_elevated) { create(:member_role, :guest, :read_vulnerability) }
      let_it_be(:guest_basic) { create(:member_role, :guest, :read_code) }
      let_it_be(:developer_lead) { create(:member_role, :developer, :admin_vulnerability) }

      let_it_be(:member_a) { create(:group_member, :guest, source: invited_group) }
      let_it_be(:member_b) { create(:group_member, :guest, source: invited_group, member_role: guest_elevated) }
      let_it_be(:member_c) { create(:group_member, :guest, source: invited_group, member_role: guest_basic) }
      let_it_be(:member_d) { create(:group_member, :developer, source: invited_group) }
      let_it_be(:member_e) { create(:group_member, :developer, source: invited_group, member_role: developer_lead) }

      let_it_be(:invited_access_level) { :guest }
      let_it_be(:invited_member_role) { nil }

      before do
        create(
          :group_group_link,
          invited_access_level,
          shared_with_group: invited_group,
          shared_group: group,
          member_role: invited_member_role
        )
      end

      shared_examples 'returns all members of the invited group' do
        it 'returns every member of the invited group' do
          expect(group.billed_shared_group_members)
            .to match_array([member_a, member_b, member_c, member_d, member_e])
        end
      end

      shared_examples 'returns empty array' do
        it 'returns no members when excluding guests' do
          expect(group.billed_shared_group_members(exclude_guests: true)).to be_empty
        end
      end

      shared_examples 'returns elevated guests from invited group' do
        it 'returns only the elevated guest when excluding guests' do
          expect(group.billed_shared_group_members(exclude_guests: true)).to match_array([member_b])
        end
      end

      shared_examples 'returns non-guests and elevated guests from invited group' do
        it 'returns developers and the elevated guest when excluding guests' do
          expect(group.billed_shared_group_members(exclude_guests: true)).to match_array([member_b, member_d, member_e])
        end
      end

      shared_examples 'returns non-guests from invited group' do
        it 'returns only developers when excluding guests' do
          expect(group.billed_shared_group_members(exclude_guests: true)).to match_array([member_d, member_e])
        end
      end

      context 'when group link is assigned a guest role' do
        let(:invited_access_level) { :guest }
        let(:invited_member_role) { nil }

        context 'with guests' do
          it_behaves_like 'returns all members of the invited group'
        end

        context 'without guests' do
          it_behaves_like 'returns empty array'
        end
      end

      context 'when group link is assigned a guest member role that does not occupy a seat' do
        let(:invited_access_level) { :guest }
        let(:invited_member_role) { guest_basic }

        context 'with guests' do
          it_behaves_like 'returns all members of the invited group'
        end

        context 'without guests' do
          it_behaves_like 'returns elevated guests from invited group'
        end
      end

      context 'when group link is assigned a guest member role that occupies a seat' do
        let(:invited_access_level) { :guest }
        let(:invited_member_role) { guest_elevated }

        context 'with guests' do
          it_behaves_like 'returns all members of the invited group'
        end

        context 'without guests' do
          it_behaves_like 'returns elevated guests from invited group'
        end
      end

      context 'when group link is assigned a non-guest role' do
        let(:invited_access_level) { :developer }
        let(:invited_member_role) { nil }

        context 'with guests' do
          it_behaves_like 'returns all members of the invited group'
        end

        context 'without guests' do
          it_behaves_like 'returns non-guests and elevated guests from invited group'
        end
      end

      context 'when group link is assigned a non-guest custom role' do
        let(:invited_access_level) { :developer }
        let(:invited_member_role) { developer_lead }

        context 'with guests' do
          it_behaves_like 'returns all members of the invited group'
        end

        context 'without guests' do
          it_behaves_like 'returns non-guests and elevated guests from invited group'
        end
      end
    end
  end

  describe '#invited_billed_user_ids' do
    let_it_be(:group) { create(:group) }
    let_it_be(:ancestor) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor) }
    let_it_be(:user) { create(:user) }

    let(:target_namespace) { group }
    let(:exclude_guests) { false }

    subject(:user_ids) { invited_group.invited_billed_user_ids(target_namespace) }

    before do
      allow(group).to receive(:exclude_guests?).and_return(exclude_guests)
    end

    it 'includes members of the invited group' do
      invited_group.add_developer(user)

      expect(user_ids).to eq([user.id])
    end

    it 'includes members of an ancestor of the invited group' do
      ancestor.add_developer(user)

      expect(user_ids).to eq([user.id])
    end

    it 'excludes members of a subgroup of the invited group' do
      invited_group.add_developer(user)
      create(:group, parent: invited_group).add_developer(create(:user))

      expect(user_ids).to eq([user.id])
    end

    it 'excludes members of a project in the invited group' do
      invited_group.add_developer(user)
      create(:project, group: invited_group).add_developer(create(:user))

      expect(user_ids).to eq([user.id])
    end

    it 'excludes bots' do
      invited_group.add_developer(user)
      invited_group.add_developer(create(:user, :project_bot))

      expect(user_ids).to eq([user.id])
    end

    it 'excludes users banned in the namespace' do
      banned_user = create(:user)
      invited_group.add_developer(user)
      invited_group.add_developer(banned_user)
      create(:namespace_ban, namespace: group, user: banned_user)

      expect(user_ids).to eq([user.id])
    end

    context 'with guests in the invited group' do
      let_it_be(:guest) { create(:user) }
      let_it_be(:elevated_guest) { create(:user) }

      before_all do
        invited_group.add_guest(guest)
        create(
          :group_member, :guest,
          source: invited_group,
          user: elevated_guest,
          member_role: create(:member_role, :guest, :read_vulnerability, namespace: ancestor)
        )
      end

      context 'when guests are billed' do
        it 'includes guests with and without a seat-occupying role' do
          expect(user_ids).to contain_exactly(guest.id, elevated_guest.id)
        end
      end

      context 'when guests are excluded' do
        let(:exclude_guests) { true }

        it 'includes only guests whose role occupies a seat' do
          expect(user_ids).to contain_exactly(elevated_guest.id)
        end
      end
    end

    context 'when the target namespace is a subgroup' do
      let_it_be(:subgroup) { create(:group, parent: group) }

      let(:target_namespace) { subgroup }

      before do
        allow(subgroup).to receive(:root_ancestor).and_return(group)
      end

      it 'excludes users banned in the root ancestor' do
        banned_user = create(:user)
        invited_group.add_developer(user)
        invited_group.add_developer(banned_user)
        create(:namespace_ban, namespace: group, user: banned_user)

        expect(user_ids).to eq([user.id])
      end

      context 'when the root ancestor excludes guests' do
        let(:exclude_guests) { true }

        it 'excludes guests without a seat-occupying role' do
          invited_group.add_developer(user)
          invited_group.add_guest(create(:user))

          expect(user_ids).to eq([user.id])
        end
      end
    end
  end

  describe '#billed_invited_group_to_project_users' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:sub_group_project) { create(:project, namespace: create(:group, parent: group)) }
    let_it_be(:ancestor_invited_group) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
    let_it_be(:invited_guest_group) { create(:group) }
    let_it_be(:sub_invited_group) { create(:group) }
    let_it_be(:sub_invited_developer) { sub_invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_guest) { invited_group.add_guest(create(:user)).user }
    let_it_be(:invited_guest_group_user) { invited_guest_group.add_developer(create(:user)).user }
    let_it_be(:ancestor_invited_developer) { ancestor_invited_group.add_developer(create(:user)).user }

    before_all do
      group.add_developer(create(:user))
      invited_group.add_developer(create(:user, :blocked))
      invited_group.add_maintainer(create(:user, :project_bot))
      invited_group.add_maintainer(create(:user, :alert_bot))
      invited_group.add_maintainer(create(:user, :support_bot))
      invited_group.add_maintainer(create(:user, :visual_review_bot))
      invited_group.add_maintainer(create(:user, :security_bot))
      invited_group.add_maintainer(create(:user, :automation_bot))
      invited_group.add_maintainer(create(:user, :admin_bot))
      create(:group_member, :invited, :developer, source: invited_group)
      create(:group_member, :awaiting, :developer, source: invited_group)
      create(:group_member, :minimal_access, source: invited_group)
      create(:group_member, :access_request, :developer, source: invited_group)
      create(:project_group_link)
      create(:project_group_link, project: project, group: invited_group)
      create(:project_group_link, project: sub_group_project, group: sub_invited_group)
      create(:project_group_link, :guest, project: project, group: invited_guest_group)
    end

    context 'with guests' do
      it 'includes active users from the other group' do
        expect(group.billed_invited_group_to_project_users)
          .to match_array([
            invited_guest,
            invited_developer,
            invited_guest_group_user,
            ancestor_invited_developer,
            sub_invited_developer
          ])
      end
    end

    context 'without guests' do
      it 'includes active users from the other group' do
        expect(group.billed_invited_group_to_project_users(exclude_guests: true))
          .to match_array([invited_developer, ancestor_invited_developer, sub_invited_developer])
      end
    end

    context 'with banned members' do
      let_it_be(:banned) { create(:project_member, :banned, :developer, source: project).user }
      let_it_be(:banned_invited_developer) { create(:group_member, :banned, :developer, source: invited_group).user }
      let_it_be(:sub_banned_invited_developer) { create(:group_member, :banned, :developer, source: sub_invited_group).user }

      it 'includes members that are banned in invited group' do
        # currently, if user is banned from "invited_group", they still has access to the linked "project"
        # hence, they are counted as a billable member
        # TODO: https://gitlab.com/gitlab-org/modelops/anti-abuse/team-tasks/-/issues/314
        expect(group.billed_invited_group_to_project_users).to include(banned_invited_developer, sub_banned_invited_developer)
      end

      it 'excludes members that are banned in group' do
        expect(group.billed_invited_group_to_project_users).to exclude(banned)
      end
    end

    context 'with duplicate users across invited groups' do
      let_it_be(:another_invited_group) { create(:group) }

      before_all do
        another_invited_group.add_developer(invited_developer)
        create(:project_group_link, project: project, group: another_invited_group)
      end

      it 'returns distinct users even if they belong to multiple invited groups' do
        expect(group.billed_invited_group_to_project_users.count)
          .to eq(group.billed_invited_group_to_project_users.distinct.count)

        expect(group.billed_invited_group_to_project_users).to include(invited_developer)
      end
    end
  end

  describe '#billed_invited_group_to_project_members' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:sub_group_project) { create(:project, namespace: create(:group, parent: group)) }
    let_it_be(:ancestor_invited_group) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
    let_it_be(:invited_guest_group) { create(:group) }
    let_it_be(:sub_invited_group) { create(:group) }
    let_it_be(:sub_invited_developer) { sub_invited_group.add_developer(create(:user)) }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)) }
    let_it_be(:invited_guest) { invited_group.add_guest(create(:user)) }
    let_it_be(:invited_guest_group_user) { invited_guest_group.add_developer(create(:user)) }
    let_it_be(:ancestor_invited_developer) { ancestor_invited_group.add_developer(create(:user)) }

    before_all do
      group.add_developer(create(:user))
      create(:group_member, :invited, :developer, source: invited_group)
      create(:group_member, :awaiting, :developer, source: invited_group)
      create(:group_member, :minimal_access, source: invited_group)
      create(:group_member, :access_request, :developer, source: invited_group)
      create(:project_group_link)
      create(:project_group_link, project: project, group: invited_group)
      create(:project_group_link, project: sub_group_project, group: sub_invited_group)
      create(:project_group_link, :guest, project: project, group: invited_guest_group)
    end

    context 'with guests' do
      it 'includes members from the other group' do
        expect(group.billed_invited_group_to_project_members)
          .to match_array([
            invited_guest,
            invited_developer,
            invited_guest_group_user,
            ancestor_invited_developer,
            sub_invited_developer
          ])
      end
    end

    context 'without guests' do
      it 'includes members from the other group' do
        expect(group.billed_invited_group_to_project_members(exclude_guests: true))
          .to match_array([invited_developer, ancestor_invited_developer, sub_invited_developer])
      end
    end

    context 'with banned members' do
      let_it_be(:banned_user) { create(:project_member, :banned, :developer, source: project).user }
      let_it_be(:banned_invited_developer) { create(:group_member, :banned, :developer, source: invited_group).user }
      let_it_be(:sub_banned_invited_developer) do
        create(:group_member, :banned, :developer, source: sub_invited_group).user
      end

      it 'includes members that are banned in invited group' do
        # currently, if user is banned from "invited_group", they still has access to the linked "project"
        # hence, they are counted as a billable member
        # TODO: https://gitlab.com/gitlab-org/modelops/anti-abuse/team-tasks/-/issues/314
        expect(group.billed_invited_group_to_project_members.map(&:user))
          .to include(banned_invited_developer, sub_banned_invited_developer)
      end

      it 'excludes members that are banned in group' do
        expect(group.billed_invited_group_to_project_members.map(&:user)).to exclude(banned_user)
      end
    end
  end

  describe '#billed_users_from_members' do
    let_it_be(:group) { create(:group) }
    let_it_be(:guest) { group.add_guest(create(:user)) }
    let_it_be(:developer) { group.add_developer(create(:user)) }
    let_it_be(:blocked_member) { group.add_developer(create(:user, :blocked)) }
    let(:members) { Member.id_in([guest, developer, blocked_member]) }

    before_all do
      group.add_maintainer(create(:user, :project_bot))
      group.add_maintainer(create(:user, :alert_bot))
      group.add_maintainer(create(:user, :support_bot))
      group.add_maintainer(create(:user, :visual_review_bot))
      group.add_maintainer(create(:user, :security_bot))
      group.add_maintainer(create(:user, :automation_bot))
      group.add_maintainer(create(:user, :admin_bot))
    end

    it 'provides users without bots' do
      expect(group.billed_users_from_members(members)).to match_array(members.map(&:user))
    end

    context 'when another merge_condition is added' do
      it 'provides users without bots' do
        expect(group.billed_users_from_members(members, merge_condition: ::User.with_state(:active)))
          .to match_array([guest, developer].map(&:user))
      end
    end
  end

  describe '#billed_group_user?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:developer) { group.add_developer(create(:user)).user }
    let_it_be(:sub_developer) { sub_group.add_developer(create(:user)).user }
    let_it_be(:guest) { group.add_guest(create(:user)).user }

    where(:user, :exclude_guests, :result) do
      ref(:developer)     | false | true
      ref(:sub_developer) | false | true
      ref(:guest)         | false | true
      ref(:developer)     | true  | true
      ref(:sub_developer) | true  | true
      ref(:guest)         | true  | false
    end

    subject { group.billed_group_user?(user, exclude_guests: exclude_guests) }

    with_them do
      it { is_expected.to eq(result) }
    end
  end

  describe '#billed_project_user?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:sub_group_project) { create(:project, namespace: create(:group, parent: group)) }
    let_it_be(:developer) { project.add_developer(create(:user)).user }
    let_it_be(:sub_developer) { sub_group_project.add_developer(create(:user)).user }
    let_it_be(:guest) { project.add_guest(create(:user)).user }

    where(:user, :exclude_guests, :result) do
      ref(:developer)     | false | true
      ref(:sub_developer) | false | true
      ref(:guest)         | false | true
      ref(:developer)     | true  | true
      ref(:sub_developer) | true  | true
      ref(:guest)         | true  | false
    end

    subject { group.billed_project_user?(user, exclude_guests: exclude_guests) }

    with_them do
      it { is_expected.to eq(result) }
    end
  end

  describe '#billed_shared_group_user?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:ancestor_invited_group) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
    let_it_be(:ancestor_invited_developer) { ancestor_invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_guest) { invited_group.add_guest(create(:user)).user }

    before_all do
      create(:group_group_link, { shared_with_group: invited_group, shared_group: group })
    end

    where(:user, :exclude_guests, :result) do
      ref(:ancestor_invited_developer) | false | true
      ref(:invited_developer)          | false | true
      ref(:invited_guest)              | false | true
      ref(:ancestor_invited_developer) | true  | true
      ref(:invited_developer)          | true  | true
      ref(:invited_guest)              | true  | false
    end

    subject { group.billed_shared_group_user?(user, exclude_guests: exclude_guests) }

    with_them do
      it { is_expected.to eq(result) }
    end
  end

  describe '#billed_shared_project_user?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, namespace: group) }
    let_it_be(:ancestor_invited_group) { create(:group) }
    let_it_be(:invited_group) { create(:group, parent: ancestor_invited_group) }
    let_it_be(:ancestor_invited_developer) { ancestor_invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_developer) { invited_group.add_developer(create(:user)).user }
    let_it_be(:invited_guest) { invited_group.add_guest(create(:user)).user }

    before_all do
      create(:project_group_link, project: project, group: invited_group)
    end

    where(:user, :exclude_guests, :result) do
      ref(:ancestor_invited_developer) | false | true
      ref(:invited_developer)          | false | true
      ref(:invited_guest)              | false | true
      ref(:ancestor_invited_developer) | true  | true
      ref(:invited_developer)          | true  | true
      ref(:invited_guest)              | true  | false
    end

    subject { group.billed_shared_project_user?(user, exclude_guests: exclude_guests) }

    with_them do
      it { is_expected.to eq(result) }
    end
  end

  describe '#eligible_for_gitlab_duo_pro_seat?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, parent: group) }
    let_it_be(:project) { create(:project, namespace: sub_group) }
    let_it_be(:user) { create(:user) }

    subject { group.eligible_for_gitlab_duo_pro_seat?(user) }

    context 'when the user has non-minimal access via group' do
      before_all do
        sub_group.add_guest(user)
      end

      it { is_expected.to be true }
    end

    context 'when the user has non-minimal access via project' do
      before_all do
        project.add_guest(user)
      end

      it { is_expected.to be true }
    end

    context 'with group invite' do
      let_it_be(:invited_group) { create(:group) }

      before_all do
        invited_group.add_guest(user)
      end

      context 'when the user has non-minimal access being invited to a group' do
        before_all do
          create(:group_group_link, shared_with_group: invited_group, shared_group: sub_group)
        end

        it { is_expected.to be true }
      end

      context 'when the user has non-minimal access being invited to a project' do
        before_all do
          create(:project_group_link, project: project, group: invited_group)
        end

        it { is_expected.to be true }
      end
    end

    context 'when the user has minimal access role' do
      before_all do
        create(:group_member, :minimal_access, user: user, source: group)
      end

      it { is_expected.to be false }
    end

    context 'when the user is not member of group' do
      it { is_expected.to be false }
    end
  end

  describe '#gitlab_duo_eligible_user_ids', :saas do
    include_context 'for billable users setup'

    subject(:eligible_user_ids) { group.gitlab_duo_eligible_user_ids }

    it 'includes distinct active users' do
      expect(eligible_user_ids).to match_array([
        group_guest.id,
        project_guest.id,
        group_developer.id,
        project_developer.id,
        invited_developer.id
      ])
    end

    it 'excludes banned members' do
      expect(eligible_user_ids).to exclude(banned_group_user.id, banned_project_user.id)
    end

    context 'with user_ids' do
      let_it_be(:outsider) { create(:user) }

      let(:listed_user_ids) do
        [
          group_guest.id,
          project_guest.id,
          invited_developer.id,
          banned_group_user.id,
          banned_project_user.id,
          outsider.id
        ]
      end

      subject(:eligible_user_ids) { group.gitlab_duo_eligible_user_ids(user_ids: listed_user_ids) }

      it 'includes only the listed eligible users' do
        expect(eligible_user_ids).to match_array([group_guest.id, project_guest.id, invited_developer.id])
      end
    end
  end

  describe '#duo_settings_path' do
    subject { group.duo_settings_path }

    context 'when GitLab.com (SaaS)', :saas_gitlab_com_subscriptions do
      it { is_expected.to eq("/groups/#{group.full_path}/-/settings/gitlab_duo/configuration") }

      context 'when the group is a subgroup' do
        let(:subgroup) { create(:group, :private, parent: group) }

        subject { subgroup.duo_settings_path }

        it { is_expected.to eq("/groups/#{subgroup.full_path}/-/edit#js-gitlab-duo-settings") }
      end
    end

    context 'when self-managed' do
      it { is_expected.to eq("/groups/#{group.full_path}/-/edit#js-gitlab-duo-settings") }
    end
  end

  describe '#capacity_left_for_user?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:user) { create(:user) }

    where(:current_user, :user_cap_available, :user_cap_reached, :existing_membership, :result) do
      ref(:user)                | false           | false              | false               | true
      ref(:user)                | false           | false              | true                | true
      ref(:user)                | false           | true               | true                | true
      ref(:user)                | true            | false              | false               | true
      ref(:user)                | true            | false              | true                | true
      ref(:user)                | true            | true               | true                | true
      ref(:user)                | true            | true               | false               | false
      nil                       | false           | false              | false               | true
      nil                       | true            | false              | false               | true
      nil                       | true            | true               | false               | false
    end

    subject { group.capacity_left_for_user?(current_user) }

    with_them do
      before do
        create(:group_member, source: group, user: current_user) if existing_membership

        allow(group).to receive_messages(user_cap_available?: user_cap_available, user_cap_reached?: user_cap_reached)
      end

      it { is_expected.to eq(result) }
    end

    context 'with security_policy_bot as a member in the group project' do
      let_it_be(:group_project) { create(:project, group: group) }
      let_it_be(:security_policy_bot) { create(:user, :security_policy_bot) }

      where(:current_user, :user_cap_available, :user_cap_reached, :existing_membership, :result) do
        ref(:security_policy_bot) | false           | false              | false               | true
        ref(:security_policy_bot) | false           | false              | true                | true
        ref(:security_policy_bot) | false           | true               | true                | true
        ref(:security_policy_bot) | true            | false              | false               | true
        ref(:security_policy_bot) | true            | false              | true                | true
        ref(:security_policy_bot) | true            | true               | true                | true
        ref(:security_policy_bot) | true            | true               | false               | true
      end

      subject { group.capacity_left_for_user?(current_user) }

      with_them do
        before do
          create(:project_member, source: group_project, user: current_user) if existing_membership

          allow(group).to receive_messages(user_cap_available?: user_cap_available, user_cap_reached?: user_cap_reached)
        end

        it { is_expected.to eq(result) }
      end
    end

    context 'when the user cap is reached with invited users', :saas_gitlab_com_subscriptions do
      let_it_be(:group) do
        create(
          :group_with_plan,
          plan: :ultimate_plan,
          namespace_settings: create(:namespace_settings, seat_control: :user_cap, new_user_signups_cap: 1)
        ) do |g|
          create(:group_member, :invited, :active, source: g) # guards the search regression on nil use
          create(:group_member, source: g)
        end
      end

      subject { group.capacity_left_for_user?(nil) }

      it { is_expected.to be(false) }
    end
  end

  describe '#has_free_or_no_subscription?', :saas do
    it 'returns true with a free plan' do
      group = create(:group_with_plan, plan: :free_plan)

      expect(group.has_free_or_no_subscription?).to be(true)
    end

    it 'returns false when the plan is not free' do
      group = create(:group_with_plan, plan: :ultimate_plan)

      expect(group.has_free_or_no_subscription?).to be(false)
    end

    it 'returns true when there is no plan' do
      group = create(:group)

      expect(group.has_free_or_no_subscription?).to be(true)
    end

    it 'returns true when there is a subscription with no plan' do
      group = create(:group)
      create(:gitlab_subscription, hosted_plan: nil, namespace: group)

      expect(group.has_free_or_no_subscription?).to be(true)
    end

    context 'when it is a subgroup' do
      let(:subgroup) { create(:group, parent: group) }

      context 'with a free plan' do
        let(:group) { create(:group_with_plan, plan: :free_plan) }

        it 'returns true' do
          expect(subgroup.has_free_or_no_subscription?).to be(true)
        end
      end

      context 'with a plan that is not free' do
        let(:group) { create(:group_with_plan, plan: :ultimate_plan) }

        it 'returns false' do
          expect(subgroup.has_free_or_no_subscription?).to be(false)
        end
      end

      context 'when there is no plan' do
        let(:group) { create(:group) }

        it 'returns true' do
          expect(subgroup.has_free_or_no_subscription?).to be(true)
        end
      end

      context 'when there is a subscription with no plan' do
        let(:group) { create(:group) }

        before do
          create(:gitlab_subscription, hosted_plan: nil, namespace: group)
        end

        it 'returns true' do
          expect(subgroup.has_free_or_no_subscription?).to be(true)
        end
      end
    end

    context 'when the group is in a billed Organization' do
      let_it_be(:billed_organization) { create(:organization) }
      let_it_be(:nominated_group) { create(:group, organization: billed_organization) }
      let_it_be_with_refind(:group_with_free_subscription) { create(:group, organization: billed_organization) }
      let_it_be(:organization_subscription) { create(:gitlab_subscription, :ultimate, namespace: nominated_group) }

      before_all do
        create(:gitlab_subscription, :free, namespace: group_with_free_subscription)
        create(:organization_gitlab_subscription, organization: billed_organization,
          gitlab_subscription: organization_subscription)
      end

      it "reads the Organization's subscription when organization_billing is enabled" do
        stub_feature_flags(organization_billing: billed_organization)

        expect(group_with_free_subscription.has_free_or_no_subscription?).to be(false)
      end

      it 'reads the own subscription when organization_billing is disabled' do
        stub_feature_flags(organization_billing: false)

        expect(group_with_free_subscription.has_free_or_no_subscription?).to be(true)
      end
    end
  end

  describe '#enforce_free_user_cap?' do
    let(:group) { build(:group) }

    where(:enforce_free_cap, :result) do
      false | false
      true  | true
    end

    subject { group.enforce_free_user_cap? }

    with_them do
      specify do
        expect_next_instance_of(Namespaces::FreeUserCap::Enforcement, group) do |instance|
          expect(instance).to receive(:enforce_cap?).and_return(enforce_free_cap)
        end

        is_expected.to eq(result)
      end
    end
  end

  describe '#exclude_guests?', :saas do
    let_it_be_with_refind(:group) { create(:group) }

    where(:actual_plan_name, :requested_plan_name, :result) do
      :free                         | nil        | false
      :premium                      | nil        | false
      :ultimate                     | nil        | true
      :ultimate_trial               | nil        | true
      :ultimate_trial_paid_customer | nil        | false
      :gold                         | nil        | true

      :free           | 'premium'  | false
      :free           | 'ultimate' | true
      :premium        | 'ultimate' | true
      :ultimate       | 'ultimate' | true
    end

    with_them do
      let!(:subscription) { build(:gitlab_subscription, actual_plan_name, namespace: group) }

      it 'returns the expected result' do
        expect(group.exclude_guests?(requested_plan_name)).to eq(result)
      end
    end
  end

  describe '#actual_plan_name', :saas do
    let_it_be(:parent) { create(:group) }
    let_it_be_with_refind(:subgroup) { create(:group, parent: parent) }

    subject(:actual_plan_name) { subgroup.actual_plan_name }

    context 'when parent group has a subscription associated' do
      before do
        create(:gitlab_subscription, :ultimate, namespace: parent)
      end

      it 'returns an associated plan name' do
        expect(actual_plan_name).to eq 'ultimate'
      end
    end

    context 'when parent group does not have subscription associated' do
      it 'returns a free plan name' do
        expect(actual_plan_name).to eq 'free'
      end
    end
  end

  describe '#users_count' do
    subject { group.users_count }

    let(:group) { create(:group) }
    let(:user) { create(:user) }

    context 'with `minimal_access_role` not licensed' do
      before do
        stub_licensed_features(minimal_access_role: false)
        create(:group_member, :minimal_access, user: user, source: group)
      end

      it 'does not count the minimal access user' do
        expect(group.users_count).to eq(0)
      end
    end

    context 'with `minimal_access_role` licensed' do
      before do
        stub_licensed_features(minimal_access_role: true)
        create(:group_member, :minimal_access, user: user, source: group)
      end

      it 'counts the minimal access user' do
        expect(group.users_count).to eq(1)
      end
    end
  end

  describe '#saml_discovery_token' do
    it 'returns existing tokens' do
      group = create(:group, saml_discovery_token: 'existing')

      expect(group.saml_discovery_token).to eq 'existing'
    end

    context 'when missing on read' do
      it 'generates a token' do
        expect(group.saml_discovery_token.length).to eq 8
      end

      it 'saves the generated token' do
        expect { group.saml_discovery_token }.to change { group.reload.read_attribute(:saml_discovery_token) }
      end

      context 'in read-only mode' do
        before do
          allow(Gitlab::Database).to receive(:read_only?).and_return(true)
          allow(group).to receive(:create_or_update).and_raise(ActiveRecord::ReadOnlyRecord)
        end

        it "doesn't raise an error as that could expose group existence" do
          expect { group.saml_discovery_token }.not_to raise_error
        end

        it 'returns a random value to prevent access' do
          expect(group.saml_discovery_token).not_to be_blank
        end
      end
    end
  end

  describe '#saml_enabled?' do
    subject { group.saml_enabled? }

    context 'when a SAML provider does not exist' do
      it { is_expected.to be(false) }
    end

    context 'when a SAML provider exists and is persisted' do
      before do
        create(:saml_provider, group: group)
      end

      it { is_expected.to be(true) }
    end

    context 'when a SAML provider is not persisted' do
      before do
        build(:saml_provider, group: group)
      end

      it { is_expected.to be(false) }
    end

    context 'when global SAML is enabled' do
      before do
        stub_basic_saml_config
      end

      it { is_expected.to be(true) }
    end
  end

  describe '#saml_group_sync_available?' do
    subject { group.saml_group_sync_available? }

    it { is_expected.to be(false) }

    context 'with group_saml_group_sync feature licensed' do
      before do
        stub_licensed_features(saml_group_sync: true)
      end

      it { is_expected.to be(false) }

      context 'with saml enabled' do
        before do
          create(:saml_provider, group: group, enabled: true)
        end

        it { is_expected.to be(true) }

        context 'when the group is a subgroup' do
          let(:subgroup) { create(:group, :private, parent: group) }

          subject { subgroup.saml_group_sync_available? }

          it { is_expected.to be(true) }
        end
      end
    end
  end

  describe '#membership_locked_for?' do
    let_it_be(:admin) { create(:admin) }

    it 'is false even under the instance-wide lock, which GroupPolicy enforces for groups', :enable_admin_mode do
      stub_application_setting(lock_memberships_to_ldap: true)

      expect(group.membership_locked_for?(create(:user), service_account: false)).to be(false)
      expect(group.membership_locked_for?(admin, service_account: true)).to be(false)
    end

    it 'follows membership_locked?, so a future group lock denies by default' do
      allow(group).to receive(:membership_locked?).and_return(true)

      expect(group.membership_locked_for?(admin, service_account: true)).to be(true)
    end
  end

  describe '#instance_membership_lock_applies?' do
    using RSpec::Parameterized::TableSyntax

    subject { group.instance_membership_lock_applies? }

    where(:ldap_lock, :saml_lock, :saml_group_sync_available, :result) do
      false | false | true  | false
      true  | false | false | true
      false | true  | true  | true
      false | true  | false | false
    end

    with_them do
      before do
        stub_application_setting(lock_memberships_to_ldap: ldap_lock, lock_memberships_to_saml: saml_lock)
        allow(group).to receive(:saml_group_sync_available?).and_return(saml_group_sync_available)
      end

      it { is_expected.to be(result) }
    end
  end

  describe "#insights_config" do
    context 'when group has no Insights project configured' do
      it 'returns the default config' do
        expect(group.insights_config).to eq(group.default_insights_config)
      end
    end

    context 'when group has an Insights project configured without a config file' do
      before do
        project = create(:project, group: group)
        group.create_insight!(project: project)
      end

      it 'returns the default config' do
        expect(group.insights_config).to eq(group.default_insights_config)
      end
    end

    context 'when group has an Insights project configured' do
      before do
        project = create(:project, :custom_repo, group: group, files: { ::Gitlab::Insights::CONFIG_FILE_PATH => insights_file_content })
        group.create_insight!(project: project)
      end

      context 'with a valid config file' do
        let(:insights_file_content) { "monthlyBugsCreated:\n  title: My chart" }

        it 'returns the insights config data' do
          insights_config = group.insights_config

          expect(insights_config).to eq(monthlyBugsCreated: { title: 'My chart' })
        end
      end

      context 'with an invalid config file' do
        let(:insights_file_content) { ': foo bar' }

        it 'returns nil' do
          expect(group.insights_config).to be_nil
        end
      end

      context 'with a structurally invalid config file' do
        let(:insights_file_content) { 'top_level_string: just_a_string' }

        it 'returns only valid entries and reports config as invalid' do
          expect(group.insights_config).to eq({})
          expect(group.insights_config_valid?).to be(false)
        end
      end

      context 'with a partially valid config file' do
        let(:insights_file_content) { "good:\n  title: Good\nbad: just_a_string" }

        it 'returns only the valid entries and reports config as invalid' do
          expect(group.insights_config).to eq(good: { title: 'Good' })
          expect(group.insights_config_valid?).to be(false)
        end
      end

      context 'with a YAML-anchor entry alongside a renderable entry' do
        let(:insights_file_content) do
          <<~YAML
            .projectsOnly:
              projects:
                only:
                  - 1
            good:
              title: Good
          YAML
        end

        it 'filters the anchor out without flagging the config as invalid' do
          expect(group.insights_config).to eq(good: { title: 'Good' })
          expect(group.insights_config_valid?).to be(true)
        end
      end
    end

    context 'when group has an Insights project configured which is in a nested group' do
      before do
        nested_group = create(:group, parent: group)
        project = create(:project, :custom_repo, group: nested_group, files: { ::Gitlab::Insights::CONFIG_FILE_PATH => insights_file_content })
        group.create_insight!(project: project)
      end

      let(:insights_file_content) { "monthlyBugsCreated:\n  title: My chart" }

      it 'returns the insights config data' do
        insights_config = group.insights_config

        expect(insights_config).to eq(monthlyBugsCreated: { title: 'My chart' })
      end
    end
  end

  describe '#any_hook_failed?' do
    let_it_be(:group) { create(:group) }

    subject { group.any_hook_failed? }

    it { is_expected.to be(false) }
  end

  describe "#execute_hooks" do
    context "group_webhooks", :request_store do
      let_it_be(:parent_group) { create(:group) }
      let_it_be(:group) { create(:group, parent: parent_group) }
      let_it_be(:group_hook) { create(:group_hook, group: group, member_events: true) }
      let_it_be(:parent_group_hook) { create(:group_hook, group: parent_group, member_events: true) }

      let(:data) { { some: 'info' } }

      shared_examples 'enabled group hooks' do
        context 'execution' do
          it 'executes the hook for self and ancestor groups by default' do
            expect(WebHookService)
              .to receive(:new)
              .with(group_hook, data, 'member_hooks', idempotency_key: anything)
              .and_call_original
            expect(WebHookService)
              .to receive(:new)
              .with(parent_group_hook, data, 'member_hooks', idempotency_key: anything)
              .and_call_original

            group.execute_hooks(data, :member_hooks)
          end
        end
      end

      context 'when group_webhooks feature is enabled through license' do
        before do
          stub_licensed_features(group_webhooks: true)
        end

        it_behaves_like 'enabled group hooks'
      end

      context 'when group_webhooks feature is enabled through usage ping features' do
        before do
          stub_usage_ping_features(true)
          allow(License).to receive(:current).and_return(nil)
        end

        it_behaves_like 'enabled group hooks'
      end

      context 'when group_webhooks feature is disabled' do
        before do
          stub_licensed_features(group_webhooks: false)
        end

        it 'does not execute the hook' do
          expect(WebHookService).not_to receive(:new)

          group.execute_hooks(data, :member_hooks)
        end
      end
    end
  end

  context 'subgroup hooks', :sidekiq_inline do
    let_it_be(:grandparent_group) { create(:group) }
    let_it_be(:parent_group) { create(:group, parent: grandparent_group) }
    let_it_be_with_refind(:subgroup) { create(:group, parent: parent_group) }
    let_it_be_with_reload(:parent_group_hook) { create(:group_hook, group: parent_group, subgroup_events: true) }

    def webhook_body(subgroup:, parent_group:, event_name:)
      {
        created_at: subgroup.created_at.xmlschema,
        updated_at: subgroup.updated_at.xmlschema,
        name: subgroup.name,
        path: subgroup.path,
        full_path: subgroup.full_path,
        group_id: subgroup.id,
        parent_name: parent_group.name,
        parent_path: parent_group.path,
        parent_full_path: parent_group.full_path,
        parent_group_id: parent_group.id,
        event_name: event_name
      }
    end

    def webhook_headers
      {
        'Content-Type' => 'application/json',
        'User-Agent' => "GitLab/#{Gitlab::VERSION}",
        'X-Gitlab-Event' => 'Subgroup Hook'
      }
    end

    before do
      parent_group.clear_memoization(:has_active_hooks)
      WebMock.stub_request(:post, parent_group_hook.url)
    end

    context 'when a subgroup is added to the parent group' do
      it 'executes the webhook' do
        subgroup = create(:group, parent: parent_group)

        expect(WebMock).to have_requested(:post, parent_group_hook.url).with(
          headers: webhook_headers,
          body: webhook_body(subgroup: subgroup, parent_group: parent_group, event_name: 'subgroup_create')
        )
      end
    end

    context 'when a subgroup is removed from the parent group' do
      it 'executes the webhook' do
        subgroup.destroy!

        expect(WebMock).to have_requested(:post, parent_group_hook.url).with(
          headers: webhook_headers,
          body: webhook_body(subgroup: subgroup, parent_group: parent_group, event_name: 'subgroup_destroy')
        )
      end
    end

    context 'when the subgroup has subgroup webhooks enabled' do
      let_it_be(:subgroup_hook) { create(:group_hook, group: subgroup, subgroup_events: true) }

      it 'does not execute the webhook on itself' do
        subgroup.destroy!

        expect(WebMock).not_to have_requested(:post, subgroup_hook.url)
      end
    end

    context 'ancestor groups' do
      let_it_be(:grand_parent_group_hook) { create(:group_hook, group: grandparent_group, subgroup_events: true) }

      before do
        WebMock.stub_request(:post, grand_parent_group_hook.url)
      end

      it 'fires webhook twice when both parent & grandparent group has subgroup_events enabled' do
        subgroup.destroy!

        expect(WebMock).to have_requested(:post, grand_parent_group_hook.url)
        expect(WebMock).to have_requested(:post, parent_group_hook.url)
      end

      context 'when parent group does not have subgroup_events enabled' do
        before do
          parent_group_hook.update!(subgroup_events: false)
        end

        it 'fires webhook once for the grandparent group when it has subgroup_events enabled' do
          subgroup.destroy!

          expect(WebMock).to have_requested(:post, grand_parent_group_hook.url)
          expect(WebMock).not_to have_requested(:post, parent_group_hook.url)
        end
      end
    end

    context 'when the group is not a subgroup' do
      let_it_be(:grand_parent_group_hook) { create(:group_hook, group: grandparent_group, subgroup_events: true) }

      it 'does not proceed to firing any webhooks' do
        allow(grandparent_group).to receive(:execute_hooks)

        expect { grandparent_group.destroy! }.to raise_error(ActiveRecord::StatementInvalid)

        expect(grandparent_group).not_to have_received(:execute_hooks)
      end
    end

    context 'when the parent group no longer exists' do
      it 'does not build the webhook payload' do
        allow(subgroup).to receive(:parent).and_return(nil)
        expect(::Gitlab::HookData::SubgroupBuilder).not_to receive(:new)

        subgroup.destroy!

        expect(WebMock).not_to have_requested(:post, parent_group_hook.url)
      end
    end

    context 'when group webhooks are unlicensed' do
      before do
        stub_licensed_features(group_webhooks: false)
      end

      it 'does not execute the webhook' do
        subgroup.destroy!

        expect(WebMock).not_to have_requested(:post, parent_group_hook.url)
      end
    end
  end

  describe '#has_active_hooks?' do
    let_it_be_with_reload(:parent_group) { create(:group) }
    let_it_be_with_reload(:group) { create(:group, parent: parent_group) }
    let(:hooks_scope) { :push_hooks }

    subject { group.has_active_hooks?(hooks_scope) }

    before do
      group.clear_memoization(:has_active_hooks)
    end

    it 'avoids calling extra queries with memoization' do
      queries = ActiveRecord::QueryRecorder.new do
        2.times { group.has_active_hooks?(:push_hooks) }
        2.times { group.has_active_hooks?(:milestone_hooks) }
        # Each line produces just one query
      end

      expect(queries.count).to eq(2)
    end

    context 'when group_webhooks feature is available' do
      before do
        stub_licensed_features(group_webhooks: true)
      end

      context 'when no hooks exist' do
        it 'returns false' do
          expect(subject).to be false
        end
      end

      context 'when hook exists for the group' do
        let_it_be_with_reload(:group_hook) { create(:group_hook, group: group, push_events: true) }

        it 'returns true for push_hooks scope' do
          expect(subject).to be true
        end

        context 'with different hook scope' do
          let(:hooks_scope) { :issues_hooks }

          it 'returns false' do
            expect(subject).to be false
          end
        end
      end

      context 'when hook exists for the ancestor group' do
        let!(:parent_hook) { create(:group_hook, group: parent_group, push_events: true) }

        it 'returns true when checking group that inherits hooks from ancestor' do
          expect(subject).to be true
        end
      end

      context 'when hook exists for unrelated group' do
        let!(:unrelated_group) { create(:group) }
        let!(:unrelated_group_hook) { create(:group_hook, group: unrelated_group, push_events: true) }

        it 'returns false' do
          expect(subject).to be false
        end
      end
    end

    context 'when group_webhooks feature is not available' do
      before do
        stub_licensed_features(group_webhooks: false)
      end

      let!(:group_hook) { create(:group_hook, group: group, push_events: true) }

      it 'returns false even when hook exists' do
        expect(subject).to be false
      end
    end
  end

  context 'when resource access token hooks for expiry notification' do
    let(:group) { create(:group) }
    let(:group_hook) { create(:group_hook, group: group, resource_access_token_events: true) }

    before do
      stub_licensed_features(group_webhooks: true)
    end

    context 'when interval is seven days' do
      let(:data) { { interval: :seven_days } }

      it 'executes webhook' do
        expect(WebHookService)
          .to receive(:new)
          .with(group_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
          .and_call_original

        group.execute_hooks(data, :resource_access_token_hooks)
      end
    end

    describe '#disable_personal_access_tokens?' do
      before do
        group.update!(disable_personal_access_tokens: true)
      end

      context 'when not licensed' do
        it 'returns false even if the database value is true' do
          expect(group.disable_personal_access_tokens?).to be_falsey
        end
      end

      context 'when licensed' do
        before do
          stub_licensed_features(disable_personal_access_tokens: true)
        end

        it 'returns false even if the database value is true' do
          expect(group.disable_personal_access_tokens?).to be_falsey
        end

        context 'on SaaS', :saas do
          before do
            stub_saas_features(disable_personal_access_tokens: true)
          end

          it 'returns true' do
            expect(group.disable_personal_access_tokens?).to be_truthy
          end

          context 'for a subgroup' do
            let(:subgroup) { create(:group, parent: group) }

            it 'returns false even if the database value is true' do
              subgroup.update!(disable_personal_access_tokens: true)

              expect(subgroup.disable_personal_access_tokens?).to be_falsey
            end
          end
        end
      end
    end

    describe '#disable_ssh_keys?' do
      before do
        group.update!(disable_ssh_keys: true)
      end

      context 'when not licensed' do
        it 'returns false even if the database value is true' do
          expect(group.disable_ssh_keys?).to be_falsey
        end
      end

      context 'when licensed' do
        before do
          stub_licensed_features(disable_ssh_keys: true)
        end

        it 'returns false even if the database value is true' do
          expect(group.disable_ssh_keys?).to be_falsey
        end

        context 'on SaaS', :saas do
          before do
            stub_saas_features(disable_ssh_keys: true)
          end

          it 'returns true' do
            expect(group.disable_ssh_keys?).to be_truthy
          end

          context 'for a subgroup' do
            let(:subgroup) { create(:group, parent: group) }

            it 'returns false even if the database value is true' do
              subgroup.update!(disable_ssh_keys: true)

              expect(subgroup.disable_ssh_keys?).to be_falsey
            end
          end
        end
      end
    end

    describe '#disable_ssh_keys_available?' do
      context 'when not licensed' do
        it 'returns false' do
          expect(group.disable_ssh_keys_available?).to be_falsey
        end
      end

      context 'when licensed' do
        before do
          stub_licensed_features(disable_ssh_keys: true)
        end

        it 'returns false' do
          expect(group.disable_ssh_keys_available?).to be_falsey
        end

        context 'on SaaS', :saas do
          before do
            stub_saas_features(disable_ssh_keys: true)
          end

          it 'returns true' do
            expect(group.disable_ssh_keys_available?).to be_truthy
          end

          context 'for a subgroup' do
            let(:subgroup) { create(:group, parent: group) }

            it 'returns false' do
              expect(subgroup.disable_ssh_keys_available?).to be_falsey
            end
          end
        end
      end
    end

    describe '#disallow_personal_snippets?' do
      before do
        group.namespace_settings.update!(allow_personal_snippets: false)
      end

      context 'when not licensed' do
        it 'returns false' do
          expect(group.disallow_personal_snippets?).to be false
        end
      end

      context 'when licensed' do
        before do
          stub_licensed_features(allow_personal_snippets: true)
        end

        it 'returns false' do
          expect(group.disallow_personal_snippets?).to be false
        end

        context 'on SaaS', :saas do
          before do
            stub_saas_features(allow_personal_snippets: true)
          end

          it 'returns true' do
            expect(group.disallow_personal_snippets?).to be true
          end

          context 'for a subgroup' do
            let(:subgroup) { create(:group, parent: group) }

            it 'returns false' do
              subgroup.namespace_settings.update!(allow_personal_snippets: false)

              expect(subgroup.disallow_personal_snippets?).to be false
            end
          end

          context 'when allow_personal_snippets is true' do
            before do
              group.namespace_settings.update!(allow_personal_snippets: true)
            end

            it 'returns false' do
              expect(group.disallow_personal_snippets?).to be false
            end
          end
        end
      end
    end

    describe '#hide_email_on_profile?' do
      it 'returns false by default' do
        expect(group.hide_email_on_profile?).to be_falsey
      end

      it 'returns true when enabled' do
        group.update!(hide_email_on_profile: true)
        expect(group.hide_email_on_profile?).to be_truthy
      end
    end

    describe '#hide_email_on_profile=' do
      it 'delegates to namespace_settings' do
        expect(group.namespace_settings).to receive(:hide_email_on_profile=).with(true)
        group.hide_email_on_profile = true
      end
    end

    context 'when setting extended_grat_expiry_webhooks_execute is disabled' do
      before do
        group.namespace_settings.update!(extended_grat_expiry_webhooks_execute: false)
      end

      context 'when interval is thirty days' do
        let(:data) { { interval: :thirty_days } }

        it 'does not execute the hook' do
          expect(WebHookService).not_to receive(:new)

          group.execute_hooks(data, :resource_access_token_hooks)
        end
      end

      context 'when interval is sixty days' do
        let(:data) { { interval: :sixty_days } }

        it 'does not execute the hook' do
          expect(WebHookService).not_to receive(:new)

          group.execute_hooks(data, :resource_access_token_hooks)
        end
      end
    end

    context 'when setting extended_grat_expiry_webhooks_execute is enabled' do
      before do
        group.namespace_settings.update!(extended_grat_expiry_webhooks_execute: true)
      end

      context 'when interval is thirty days' do
        let(:data) { { interval: :thirty_days } }

        it 'executes webhook' do
          expect(WebHookService)
            .to receive(:new)
            .with(group_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
            .and_call_original

          group.execute_hooks(data, :resource_access_token_hooks)
        end
      end

      context 'when interval is sixty days' do
        let(:data) { { interval: :sixty_days } }

        it 'executes webhook' do
          expect(WebHookService)
            .to receive(:new)
            .with(group_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
            .and_call_original

          group.execute_hooks(data, :resource_access_token_hooks)
        end
      end
    end

    context 'when group has subgroup with same webhook configured' do
      let(:subgroup) { create(:group, parent: group) }
      let(:subgroup_hook) { create(:group_hook, group: subgroup, resource_access_token_events: true) }
      let(:data) { { interval: :thirty_days } }

      context 'when setting extended_grat_expiry_webhooks_execute is disabled for parent group' do
        before do
          group.namespace_settings.update!(extended_grat_expiry_webhooks_execute: false)
        end

        context 'when subgroup setting is enabled' do
          before do
            subgroup.namespace_settings.update!(extended_grat_expiry_webhooks_execute: true)
          end

          it 'executes webhook for subgroup and not parent group' do
            expect(WebHookService)
              .to receive(:new)
              .with(subgroup_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
              .and_call_original

            expect(WebHookService)
              .not_to receive(:new)
              .with(group_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
              .and_call_original

            subgroup.execute_hooks(data, :resource_access_token_hooks)
          end
        end

        context 'when subgroup setting is disabled' do
          before do
            subgroup.namespace_settings.update!(extended_grat_expiry_webhooks_execute: false)
          end

          it 'does not execute webhook for subgroup and not parent group' do
            expect(WebHookService).not_to receive(:new)

            subgroup.execute_hooks(data, :resource_access_token_hooks)
          end
        end
      end

      context 'when setting extended_grat_expiry_webhooks_execute is enabled for parent group' do
        before do
          group.namespace_settings.update!(extended_grat_expiry_webhooks_execute: true)
        end

        context 'when subgroup setting is enabled' do
          before do
            subgroup.namespace_settings.update!(extended_grat_expiry_webhooks_execute: true)
          end

          it 'executes webhook both for subgroup and parent group' do
            expect(WebHookService)
              .to receive(:new)
              .with(subgroup_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
              .and_call_original

            expect(WebHookService)
              .to receive(:new)
              .with(group_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
              .and_call_original

            subgroup.execute_hooks(data, :resource_access_token_hooks)
          end
        end

        context 'when subgroup setting is disabled' do
          before do
            subgroup.namespace_settings.update!(extended_grat_expiry_webhooks_execute: false)
          end

          it 'does not execute webhook for subgroup, but does execute for parent group' do
            expect(WebHookService)
              .not_to receive(:new)
              .with(subgroup_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
              .and_call_original

            expect(WebHookService)
              .to receive(:new)
              .with(group_hook, data, 'resource_access_token_hooks', idempotency_key: anything)
              .and_call_original

            subgroup.execute_hooks(data, :resource_access_token_hooks)
          end
        end
      end
    end
  end

  describe '#owners_emails' do
    let(:user) { create(:user, email: 'bob@example.com') }

    before do
      group.add_owner(user)
    end

    subject { group.owners_emails }

    it { is_expected.to match([user.email]) }
  end

  describe "#access_level_roles" do
    let_it_be(:group) { create(:group) }

    before do
      stub_licensed_features(minimal_access_role: true)
    end

    it "returns the correct roles" do
      expect(group.access_level_roles).to eq(
        {
          "Minimal Access" => 5,
          "Guest" => 10,
          "Planner" => 15,
          "Reporter" => 20,
          "Security Manager" => 25,
          "Developer" => 30,
          "Maintainer" => 40,
          "Owner" => 50
        }
      )
    end
  end

  describe 'Releases Stats' do
    context 'when there are no releases' do
      describe '#releases_count' do
        it 'returns 0' do
          expect(group.releases_count).to eq(0)
        end
      end

      describe '#releases_percentage' do
        it 'returns 0 and does not attempt to divide by 0' do
          expect(group.releases_percentage).to eq(0)
        end
      end
    end

    context 'when there are some releases' do
      before do
        subgroup_1 = create(:group, parent: group)
        subgroup_2 = create(:group, parent: subgroup_1)

        project_in_group = create(:project, group: group)
        _project_in_subgroup_1 = create(:project, group: subgroup_1)
        project_in_subgroup_2 = create(:project, group: subgroup_2)
        project_in_unrelated_group = create(:project)

        create(:release, project: project_in_group)
        create(:release, project: project_in_subgroup_2)
        create(:release, project: project_in_unrelated_group)
      end

      describe '#releases_count' do
        it 'counts all releases for group and descendants' do
          expect(group.releases_count).to eq(2)
        end
      end

      describe '#releases_percentage' do
        it 'calculates projects with releases percentage for group and descendants' do
          # 2 out of 3 projects have releases
          expect(group.releases_percentage).to eq(67)
        end
      end
    end
  end

  describe '#repository_storage', :aggregate_failures do
    context 'when wiki does not have a tracked repository storage' do
      it 'returns the default shard' do
        expect(::Repository).to receive(:pick_storage_shard).and_call_original
        expect(subject.repository_storage).to eq('default')
      end
    end

    context 'when wiki has a tracked repository storage' do
      it 'returns the persisted shard' do
        group.wiki.create_wiki_repository

        expect(group.group_wiki_repository).to receive(:shard_name).and_return('foo')

        expect(group.repository_storage).to eq('foo')
      end
    end
  end

  describe '#user_cap_reached?' do
    subject(:user_cap_reached_for_group?) { group.user_cap_reached? }

    context 'when user cap feature is not available' do
      before do
        allow(group).to receive(:user_cap_available?).and_return(false)
      end

      it { is_expected.to be_falsey }
    end

    context 'when user cap feature is available' do
      before do
        allow(group).to receive(:user_cap_available?).and_return(true)
      end

      let(:seat_control) { :off }
      let(:new_user_signups_cap) { nil }

      shared_examples 'returning the right value for user_cap_reached?' do
        before do
          allow(root_group).to receive(:user_cap_available?).and_return(true)
          root_group.namespace_settings.update!(seat_control: seat_control, new_user_signups_cap: new_user_signups_cap)
        end

        context 'when no user cap has been set to that root ancestor' do
          it { is_expected.to be_falsey }
        end

        context 'when a user cap has been set to that root ancestor' do
          let(:seat_control) { :user_cap }
          let(:new_user_signups_cap) { 100 }

          before do
            allow(root_group).to receive(:billable_members_count).and_return(billable_members_count)
            allow(group).to receive(:root_ancestor).and_return(root_group)
          end

          context 'when this cap is higher than the number of billable members' do
            let(:billable_members_count) { new_user_signups_cap - 10 }

            it { is_expected.to be_falsey }
          end

          context 'when this cap is the same as the number of billable members' do
            let(:billable_members_count) { new_user_signups_cap }

            it { is_expected.to be_truthy }
          end

          context 'when this cap is lower than the number of billable members' do
            let(:billable_members_count) { new_user_signups_cap + 10 }

            it { is_expected.to be_truthy }
          end
        end
      end

      context 'when this group has no root ancestor' do
        it_behaves_like 'returning the right value for user_cap_reached?' do
          let(:root_group) { group }
        end
      end

      context 'when this group has a root ancestor' do
        it_behaves_like 'returning the right value for user_cap_reached?' do
          let(:root_group) { create(:group, children: [group]) }
        end
      end
    end
  end

  describe '#calculate_reactive_cache' do
    let(:group) { build(:group) }

    subject { group.calculate_reactive_cache }

    it 'returns cache data for the free plan members count' do
      expect(group).to receive(:billable_members_count).and_return(5)

      is_expected.to eq(5)
    end
  end

  describe '#shared_externally?' do
    let_it_be_with_refind(:group) { create(:group) }
    let_it_be(:subgroup_1) { create(:group, parent: group) }
    let_it_be(:subgroup_2) { create(:group, parent: group) }
    let_it_be(:external_group) { create(:group) }
    let_it_be(:project) { create(:project, group: subgroup_1) }

    subject(:shared_externally?) { group.shared_externally? }

    it 'returns false when the group is not shared outside of the namespace hierarchy' do
      expect(shared_externally?).to be false
    end

    it 'returns true when the group is shared outside of the namespace hierarchy' do
      create(:group_group_link, shared_group: group, shared_with_group: external_group)

      expect(shared_externally?).to be true
    end

    it 'returns false when the group is shared internally within the namespace hierarchy' do
      create(:group_group_link, shared_group: subgroup_1, shared_with_group: subgroup_2)

      expect(shared_externally?).to be false
    end

    it 'returns true when a subgroup is shared outside of the namespace hierarchy' do
      create(:group_group_link, shared_group: subgroup_1, shared_with_group: external_group)

      expect(shared_externally?).to be true
    end

    it 'returns false when the only shared groups are outside of the namespace hierarchy' do
      create(:group_group_link)

      expect(shared_externally?).to be false
    end

    it 'returns true when the group project is shared outside of the namespace hierarchy' do
      create(:project_group_link, project: project, group: external_group)

      expect(shared_externally?).to be true
    end

    it 'returns false when the group project is only shared internally within the namespace hierarchy' do
      create(:project_group_link, project: project, group: subgroup_2)

      expect(shared_externally?).to be false
    end
  end

  it_behaves_like 'can move repository storage' do
    let_it_be(:container) { create(:group, :wiki_repo) }

    let(:repository) { container.wiki.repository }
  end

  describe '#unique_project_download_limit_enabled?' do
    let_it_be(:group) { create(:group) }

    let(:licensed_feature_available) { true }

    before do
      stub_licensed_features(unique_project_download_limit: licensed_feature_available)
    end

    subject { group.unique_project_download_limit_enabled? }

    it { is_expected.to be true }

    context 'when licensed feature is not available' do
      let(:licensed_feature_available) { false }

      it { is_expected.to be false }
    end

    context 'when sub-group' do
      let(:subgroup) { create(:group, parent: group) }

      subject { subgroup.unique_project_download_limit_enabled? }

      it { is_expected.to be false }
    end
  end

  describe '#has_dependencies?' do
    subject { group.has_dependencies? }

    it 'returns false when group does not have dependencies' do
      is_expected.to be(false)
    end

    it 'returns true when group does have dependencies' do
      project = create(:project, group: group)
      create(:sbom_occurrence, project: project)

      is_expected.to be(true)
    end

    it 'returns false if dependencies only exist on archived projects' do
      project = create(:project, :archived, group: group)
      create(:sbom_occurrence, project: project)

      is_expected.to be(false)
    end
  end

  describe '#sbom_occurrences' do
    let_it_be(:group) { create(:group) }

    subject { group.sbom_occurrences }

    it { is_expected.to be_empty }

    context 'with projects in group' do
      let_it_be(:project) { create(:project, group: group) }
      let_it_be(:archived_project) { create(:project, :archived, group: group) }

      it { is_expected.to be_empty }

      context 'with occurrences' do
        let_it_be(:sbom_occurrence) { create(:sbom_occurrence, project: project) }
        let_it_be(:archived_occurrence) { create(:sbom_occurrence, project: archived_project) }

        it 'returns occurrences from unarchived projects' do
          occurrence = subject.first

          expect(occurrence).to eq(sbom_occurrence)
        end
      end
    end
  end

  describe '#reached_project_access_token_limit?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:bot_user) { create(:user, :project_bot) }
    let(:project) { build(:project, namespace: group) }

    before_all do
      create(:plan_limits, :ultimate_trial_plan, project_access_token_limit: 1)
    end

    context 'when not in a saas environment' do
      it 'returns false when group project has a token' do
        project.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user)

        expect(group.reached_project_access_token_limit?).to be(false)
      end
    end

    context 'when in a saas environment', :saas do
      before do
        create(:gitlab_subscription, :ultimate_trial, namespace: group)
      end

      it 'returns false when the limit has not been reached' do
        expect(group.reached_project_access_token_limit?).to be(false)
      end

      it 'returns true when the limit has been reached' do
        project.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user)

        expect(group.reached_project_access_token_limit?).to be(true)
      end

      it 'returns true for a subgroup when a root group project has a token' do
        subgroup = create(:group, parent: group)
        project.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user)

        expect(subgroup.reached_project_access_token_limit?).to be(true)
      end

      it 'returns true for the root group when a subgroup project has a token' do
        subgroup = create(:group, parent: group)
        sub_project = build(:project, namespace: subgroup)
        sub_project.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user)

        expect(group.reached_project_access_token_limit?).to be(true)
      end

      it 'returns true for a subgroup when another subgroup project has a token' do
        subgroup_a = create(:group, parent: group)
        subgroup_b = create(:group, parent: group)
        sub_project = build(:project, namespace: subgroup_a)
        sub_project.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user)

        expect(subgroup_b.reached_project_access_token_limit?).to be(true)
      end

      it 'does not count group tokens' do
        group.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user)

        expect(group.reached_project_access_token_limit?).to be(false)
      end

      it 'does not count personal tokens' do
        user = create(:user)
        group.add_maintainer(user)
        create(:personal_access_token, user: user)

        expect(group.reached_project_access_token_limit?).to be(false)
      end

      it 'does not count expired tokens' do
        project.add_maintainer(bot_user)
        create(:personal_access_token, user: bot_user, expires_at: 1.day.ago)

        expect(group.reached_project_access_token_limit?).to be(false)
      end
    end
  end

  describe '#resource_parent' do
    it 'returns self' do
      expect(group.resource_parent).to eq(group)
    end
  end

  describe '#jira_issues_integration_available?' do
    subject { group.jira_issues_integration_available? }

    context 'licensed' do
      before do
        stub_licensed_features(jira_issues_integration: true)
      end

      it 'returns true for licensed instance' do
        is_expected.to be true
      end
    end

    context 'unlicensed' do
      before do
        stub_licensed_features(jira_issues_integration: false)
      end

      it 'returns false for unlicensed instance' do
        is_expected.to be false
      end
    end
  end

  describe '#multiple_approval_rules_available?' do
    subject { group.multiple_approval_rules_available? }

    context 'licensed' do
      before do
        stub_licensed_features(multiple_approval_rules: true)
      end

      it 'returns true for licensed instance' do
        is_expected.to be true
      end
    end

    context 'unlicensed' do
      before do
        stub_licensed_features(multiple_approval_rules: false)
      end

      it 'returns false for unlicensed instance' do
        is_expected.to be false
      end
    end
  end

  describe '#block_seat_overages?', :saas do
    where(:subscriptions, :seat_control, :user_cap, :result) do
      true  | :off            | nil | false
      true  | :user_cap       | 1   | false
      true  | :block_overages | nil | true
      false | :off            | nil | false
      false | :block_overages | nil | false
    end

    with_them do
      before do
        stub_saas_features(gitlab_com_subscriptions: subscriptions)
        group.namespace_settings.update!(seat_control: seat_control, new_user_signups_cap: user_cap)
      end

      it 'returns the expected result' do
        expect(group.block_seat_overages?).to eq(result)
      end
    end
  end

  describe 'seat_overage?' do
    let_it_be_with_refind(:group) { create(:group) }

    context 'without a gitlab subscription' do
      it 'returns false' do
        expect(group.seat_overage?).to be(false)
      end
    end

    context 'with a gitlab subscription', :saas do
      let_it_be(:subscription) { create(:gitlab_subscription, :ultimate, namespace: group, seats: 1) }

      context 'with a reactive cache hit' do
        before do
          synchronous_reactive_cache(group)
        end

        it 'returns false when there are available seats' do
          expect(group.seat_overage?).to be(false)
        end

        it 'returns false when all seats are taken, but there is no overage' do
          group.add_developer(create(:user))

          expect(group.seat_overage?).to be(false)
        end

        it 'returns true when the number of users exceeds the number of seats' do
          group.add_developer(create(:user))
          group.add_developer(create(:user))

          expect(group.seat_overage?).to be(true)
        end

        it 'does not count non-billable members as consuming a seat' do
          group.add_developer(create(:user))
          group.add_guest(create(:user))

          expect(group.seat_overage?).to be(false)
        end
      end

      context 'with a reactive cache miss' do
        before do
          stub_reactive_cache(group, nil)
        end

        it 'returns false' do
          group.add_developer(create(:user))
          group.add_developer(create(:user))

          expect(group.seat_overage?).to be(false)
        end
      end
    end
  end

  describe '#licensed_ai_features_available?' do
    subject { group.licensed_ai_features_available? }

    where(:ai_features, :ai_chat, :licensed_ai_features_available) do
      true | true | true
      true | false | true
      false | true | true
      false | false | false
    end

    with_them do
      before do
        stub_licensed_features(ai_features: ai_features, ai_chat: ai_chat)
      end

      it { is_expected.to be(licensed_ai_features_available) }
    end

    context 'when on SaaS with an active gitlab_credits add-on', :saas do
      before do
        stub_licensed_features(ai_features: false, ai_chat: false)
        stub_saas_features(gitlab_duo_saas_only: true)
        create(:gitlab_subscription_add_on_purchase, :gitlab_credits, namespace: group)
      end

      it { is_expected.to be_truthy }
    end

    context 'when self-managed with an active gitlab_credits add-on' do
      before do
        stub_licensed_features(ai_features: false, ai_chat: false)
        create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :self_managed,
          organization: group.organization)
      end

      it { is_expected.to be_truthy }
    end
  end

  describe '#licensed_duo_core_features_available?' do
    subject { group.licensed_duo_core_features_available? }

    where(:code_suggestions, :ai_chat, :result) do
      true  | true  | true
      true  | false | true
      false | true  | true
      false | false | false
    end

    with_them do
      before do
        stub_licensed_features(code_suggestions: code_suggestions, ai_chat: ai_chat)
      end

      it { is_expected.to be(result) }
    end
  end

  describe '#duo_sast_fp_detection_enabled?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }

    subject { group.duo_sast_fp_detection_enabled? }

    context 'when at least one project in the group has SAST FP detection enabled' do
      before_all do
        create(:project, group: group) # a second project without the setting enabled
        project.project_setting.update!(duo_sast_fp_detection_enabled: true)
      end

      it { is_expected.to be(true) }
    end

    context 'when no project in the group has SAST FP detection enabled' do
      it { is_expected.to be(false) }
    end
  end

  describe '#duo_sast_vr_workflow_enabled?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }

    subject { group.duo_sast_vr_workflow_enabled? }

    context 'when a project in the group has the VR workflow enabled' do
      before_all do
        project.project_setting.update!(duo_sast_vr_workflow_enabled: true)
      end

      it { is_expected.to be(true) }
    end

    context 'when no project in the group has the VR workflow enabled' do
      it { is_expected.to be(false) }
    end
  end

  describe '#share_with_group_lock' do
    let_it_be_with_refind(:group) { create(:group) }
    let(:settings) { group.namespace_settings }

    context 'when the namespace settings seat_control is set to user_cap', :saas do
      before do
        group.namespace_settings.update!(seat_control: :user_cap, new_user_signups_cap: 1)
      end

      it 'can be independently configured' do
        expect(group.share_with_group_lock).to be_falsey

        group.update!(share_with_group_lock: true)

        expect(group.reload.share_with_group_lock).to be_truthy
      end
    end

    it 'can be independently configured when block seat overages is enabled', :saas do
      expect(group.share_with_group_lock).to be(false)

      settings.update!(seat_control: :block_overages)

      expect(group.reload.share_with_group_lock).to be(false)

      group.update!(share_with_group_lock: true)

      expect(group.reload.share_with_group_lock).to be(true)
    end

    context 'when block seat overages is already enabled for the group', :saas do
      before do
        settings.update!(seat_control: :block_overages)
      end

      it 'can be independently configured' do
        expect(group.share_with_group_lock).to be_falsey

        group.update!(share_with_group_lock: true)

        expect(group.reload.share_with_group_lock).to be_truthy

        group.update!(share_with_group_lock: false)

        expect(group.reload.share_with_group_lock).to be_falsey
      end
    end
  end

  describe '#can_manage_extensions_marketplace_for_enterprise_users?' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:child_group) { create(:group, parent: root_group) }

    subject(:can_manage_extensions_marketplace_for_enterprise_users?) { group.can_manage_extensions_marketplace_for_enterprise_users? }

    where(:group, :licensed_feature_available, :settings_enabled, :expected) do
      ref(:root_group)  | true  | true  | true
      ref(:child_group) | true  | true  | false
      ref(:root_group)  | false | true  | false
      ref(:root_group)  | true  | false | false
    end

    with_them do
      before do
        allow(::WebIde::ExtensionMarketplace).to receive(:feature_enabled_from_application_settings?).and_return(settings_enabled)
        stub_licensed_features(disable_extensions_marketplace_for_enterprise_users: licensed_feature_available)
      end

      it { is_expected.to eq(expected) }
    end
  end

  describe "#active_compliance_frameworks?" do
    let_it_be(:framework) { create :compliance_framework }
    let_it_be_with_refind(:group) { framework.namespace }

    context 'without default framework' do
      context 'without assigned projects' do
        it 'returns false' do
          expect(group.active_compliance_frameworks?).to be false
        end
      end

      context 'with assigned projects' do
        let_it_be(:project) { create :project, namespace: group }

        it 'returns true' do
          ComplianceManagement::ComplianceFramework::ProjectSettings.find_or_create_by_project(project, framework)

          expect(group.reset.active_compliance_frameworks?).to be true
        end
      end
    end

    context 'with default framework' do
      before do
        group.namespace_settings.update!(default_compliance_framework_id: framework.id)
      end

      context 'without assigned projects' do
        it 'returns false' do
          expect(group.active_compliance_frameworks?).to be false
        end
      end

      context 'with assigned projects' do
        let_it_be(:project) { create :project, namespace: group }

        it 'returns true' do
          ComplianceManagement::ComplianceFramework::ProjectSettings.find_or_create_by_project(project, framework)

          expect(group.reset.active_compliance_frameworks?).to be true
        end
      end
    end
  end

  describe '#enterprise_users_extensions_marketplace_enabled?' do
    let_it_be_with_reload(:group) { create(:group) }

    subject(:enterprise_users_extensions_marketplace_enabled?) { group.enterprise_users_extensions_marketplace_enabled? }

    where(:value, :licensed_feature_available, :expected) do
      true  | true  | true
      false | true  | false
      false | false | true
    end

    with_them do
      before do
        group.update!(enterprise_users_extensions_marketplace_enabled: value)
        allow(::WebIde::ExtensionMarketplace).to receive(:feature_enabled_from_application_settings?).and_return(true)
        stub_licensed_features(disable_extensions_marketplace_for_enterprise_users: licensed_feature_available)
      end

      it { is_expected.to eq(expected) }
    end
  end

  describe '#extended_grat_expiry_webhooks_execute?' do
    let(:group) { create(:group) }

    context 'when extended_grat_expiry_webhooks_execute = true' do
      before do
        group.extended_grat_expiry_webhooks_execute = true
      end

      context 'when licensed feature is available' do
        before do
          stub_licensed_features(group_webhooks: true)
        end

        it 'delegates the field to namespace settings and return true' do
          expect(group.namespace_settings).to receive(:extended_grat_expiry_webhooks_execute?).and_call_original

          expect(group.extended_grat_expiry_webhooks_execute?).to be_truthy
        end
      end

      it 'returns false if licensed feature is not available' do
        expect(group.extended_grat_expiry_webhooks_execute?).to be_truthy
      end
    end

    context 'when extended_grat_expiry_webhooks_execute=false' do
      before do
        group.extended_grat_expiry_webhooks_execute = false
      end

      context 'when licensed feature is available' do
        before do
          stub_licensed_features(group_webhooks: true)
        end

        it 'delegates the field to namespace settings and returns false' do
          expect(group.namespace_settings).to receive(:extended_grat_expiry_webhooks_execute?).and_call_original

          expect(group.extended_grat_expiry_webhooks_execute?).to be_falsey
        end
      end
    end
  end

  describe '#scim_identities' do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_scim_identity) { create(:group_scim_identity, group: group) }

    it 'returns group_scim_identities' do
      expect(group.scim_identities).to match_array([group_scim_identity])
    end
  end

  describe '#scim_oauth_access_token' do
    let_it_be(:group) { create(:group) }
    let_it_be(:group_scim_token) { create(:group_scim_auth_access_token, group: group) }

    it 'returns group_scim_identities' do
      expect(group.scim_auth_access_token).to eql(group_scim_token)
    end
  end

  describe '#destroy' do
    it_behaves_like 'create audits for user add-on assignments' do
      let(:entity) { group }
    end

    context 'when the group is the sole approver on a protected environment' do
      let!(:protected_environment) { create(:protected_environment) }
      let!(:approval_rule) do
        create(:protected_environment_approval_rule, protected_environment: protected_environment, group: group)
      end

      it 'reassigns the approval rule as part of the same destroy, not beforehand', :aggregate_failures do
        expect(group.destroy).to eq(group)

        expect(described_class.exists?(group.id)).to be(false)

        approval_rule.reload
        expect(approval_rule.group_id).to be_nil
        expect(approval_rule.access_level).to eq(Gitlab::Access::MAINTAINER)
      end

      it 'rolls back the reassignment together with the rest of destroy on failure', :aggregate_failures do
        # Proves the two happen in one transaction: if this ran beforehand
        # in its own already-committed transaction, a later failure in
        # destroy couldn't undo it.
        allow(::ProtectedEnvironment).to receive(:reassign_sole_group_approver).and_raise(StandardError, 'boom')

        expect { group.destroy! }.to raise_error(StandardError, 'boom')

        expect(described_class.exists?(group.id)).to be(true)
        expect(approval_rule.reload.group_id).to eq(group.id)
      end
    end

    context 'when the group is a redundant (non-sole) approver on a protected environment' do
      let!(:protected_environment) { create(:protected_environment) }
      let!(:approval_rule) do
        create(:protected_environment_approval_rule, protected_environment: protected_environment, group: group)
      end

      let!(:other_approval_rule) do
        create(:protected_environment_approval_rule, protected_environment: protected_environment, user: create(:user))
      end

      it 'destroys the group without reassigning the rule' do
        group.destroy!

        expect(ProtectedEnvironments::ApprovalRule.exists?(approval_rule.id)).to be(false)
        expect(ProtectedEnvironments::ApprovalRule.exists?(other_approval_rule.id)).to be(true)
      end
    end

    context 'when the group is not an approver on any protected environment' do
      it 'allows the destroy' do
        expect(group.destroy).to eq(group)
      end
    end
  end

  describe '#enterprise_user_settings_available?' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }

    context 'when all conditions are met' do
      let_it_be(:current_user) { create(:user) }

      before_all do
        root_group.add_owner(current_user)
      end

      before do
        allow(root_group).to receive(:domain_verification_available?).and_return(true)
      end

      it 'returns true for root group' do
        expect(root_group.enterprise_user_settings_available?(current_user)).to be_truthy
      end

      it 'returns false for subgroup' do
        expect(subgroup.enterprise_user_settings_available?(current_user)).to be_falsey
      end
    end

    context 'when domain verification is not available' do
      let_it_be(:current_user) { create(:user) }

      before_all do
        root_group.add_owner(current_user)
      end

      before do
        allow(root_group).to receive(:domain_verification_available?).and_return(false)
      end

      it 'returns false' do
        expect(root_group.enterprise_user_settings_available?(current_user)).to be_falsey
      end
    end

    context 'when the user does not have read_enterprise_user permission' do
      let_it_be(:current_user) { create(:user) }

      before_all do
        root_group.add_developer(current_user)
      end

      before do
        allow(root_group).to receive(:domain_verification_available?).and_return(true)
      end

      it 'returns false' do
        expect(root_group.enterprise_user_settings_available?(current_user)).to be_falsey
      end
    end
  end

  describe '#virtual_registry_policy_subject' do
    subject { group.virtual_registry_policy_subject }

    it { is_expected.to be_a(::VirtualRegistries::Policies::Group).and have_attributes(group:) }
  end

  describe '#lifecycles' do
    context 'with system-defined lifecycles' do
      let_it_be(:system_defined_lifecycles) { ::WorkItems::Statuses::SystemDefined::Lifecycle.all }

      it 'returns system-defined lifecycles' do
        expect(group.lifecycles).to eq(system_defined_lifecycles)
      end
    end

    context 'with custom lifecycles' do
      let!(:custom_lifecycle) { create(:work_item_custom_lifecycle, namespace: group) }

      it 'returns custom lifecycles' do
        expect(group.lifecycles).to contain_exactly(custom_lifecycle)
      end
    end
  end

  it_behaves_like 'a resource that has custom roles', :group

  describe '#roles_user_can_assign' do
    subject(:roles_user_can_assign) { resource.roles_user_can_assign(user) }

    let(:user) { create(:user) }
    let(:resource) { group }
    let(:membership) { create(:group_member, user: user, group: resource) }

    before do
      membership.update!(access_level: access_level_value(:guest))
    end

    context 'when minimal_access_role is not enabled' do
      specify { expect(roles_user_can_assign.keys).to match_array(['Guest']) }
    end

    context 'when minimal_access_role is enabled' do
      before do
        stub_licensed_features(minimal_access_role: true)
      end

      specify { expect(roles_user_can_assign.keys).to match_array(['Guest', 'Minimal Access']) }
    end
  end

  describe '#gitlab_credits_entitled?' do
    subject { group.gitlab_credits_entitled? }

    context 'when group_usage_billing licensed feature is available' do
      before do
        stub_licensed_features(group_usage_billing: true)
      end

      it { is_expected.to be(true) }
    end

    context 'when group has an active gitlab_credits add-on purchase' do
      before do
        create(:gitlab_subscription_add_on_purchase, :gitlab_credits, :active, namespace: group)
      end

      it { is_expected.to be(true) }
    end

    context 'when neither condition is met' do
      before do
        stub_licensed_features(group_usage_billing: false)
      end

      it { is_expected.to be(false) }
    end
  end

  describe '#duo_beta_flows_enabled?' do
    let(:group) { build_stubbed(:group) }

    # Defined on Namespace; this covers the inherited path. Full matrix in namespace_spec.
    it 'is inherited from Namespace' do
      stub_saas_features(gitlab_com_subscriptions: true)
      allow(group).to receive(:experiment_features_enabled).and_return(true)

      expect(group.duo_beta_flows_enabled?).to be(true)
    end
  end

  describe '#dependency_firewall_setting_available?', feature_category: :dependency_firewall do
    let_it_be(:group) { create(:group) }

    subject(:available) { group.dependency_firewall_setting_available? }

    before do
      stub_licensed_features(dependency_firewall: true)
    end

    context 'when on GitLab.com', :saas_dependency_firewall do
      it { is_expected.to be(true) }

      context 'when the group is not a top-level group' do
        let_it_be(:group) { create(:group, :nested) }

        it { is_expected.to be(false) }
      end

      context 'when the dependency_firewall licensed feature is unavailable' do
        before do
          stub_licensed_features(dependency_firewall: false)
        end

        it { is_expected.to be(false) }
      end

      context 'when the dependency_firewall_access feature flag is disabled' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it { is_expected.to be(false) }
      end
    end

    context 'when not on GitLab.com' do
      it { is_expected.to be(false) }
    end
  end

  describe '#ai_governance_setting_available?', feature_category: :ai_governance do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }

    it 'is available for top-level groups and subgroups', :aggregate_failures do
      expect(root_group.ai_governance_setting_available?).to be(true)
      expect(subgroup.ai_governance_setting_available?).to be(true)
    end

    context 'when the ai_governance_settings_page feature flag is disabled' do
      before do
        stub_feature_flags(ai_governance_settings_page: false)
      end

      it 'is not available for top-level groups or subgroups', :aggregate_failures do
        expect(root_group.ai_governance_setting_available?).to be(false)
        expect(subgroup.ai_governance_setting_available?).to be(false)
      end
    end

    context 'when the feature flag is enabled only for another root group' do
      before do
        stub_feature_flags(ai_governance_settings_page: create(:group))
      end

      it 'is not available' do
        expect(subgroup.ai_governance_setting_available?).to be(false)
      end
    end
  end

  describe '#secure_settings_available?', feature_category: :dependency_firewall do
    let_it_be(:group) { create(:group) }

    subject { group.secure_settings_available? }

    before do
      allow(group).to receive_messages(dependency_firewall_setting_available?: false,
        ai_governance_setting_available?: false)
      allow(::SecretsManagement::Availability).to receive(:namespace_configurable?).with(group).and_return(false)
    end

    it { is_expected.to be(false) }

    context 'when the AI Governance setting is available' do
      before do
        allow(group).to receive(:ai_governance_setting_available?).and_return(true)
      end

      it { is_expected.to be(true) }
    end

    context 'when the dependency firewall setting is available' do
      before do
        allow(group).to receive(:dependency_firewall_setting_available?).and_return(true)
      end

      it { is_expected.to be(true) }
    end

    context 'when the secrets manager setting is available' do
      before do
        allow(::SecretsManagement::Availability).to receive(:namespace_configurable?).with(group).and_return(true)
      end

      it { is_expected.to be(true) }
    end
  end

  describe '#can_configure_enterprise_user_account_deletion?', feature_category: :user_management do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:owner) { create(:user) }

    before_all do
      root_group.add_owner(owner)
    end

    before do
      stub_licensed_features(prevent_enterprise_user_account_deletion: true)
      allow(root_group).to receive(:domain_verification_available?).and_return(true)
    end

    context 'on SaaS', :saas do
      before do
        stub_saas_features(prevent_enterprise_user_account_deletion: true)
      end

      it 'returns true for root group with owner' do
        expect(root_group.can_configure_enterprise_user_account_deletion?(owner)).to be(true)
      end

      it 'returns false for subgroup' do
        expect(subgroup.can_configure_enterprise_user_account_deletion?(owner)).to be(false)
      end

      context 'when domain verification is not available' do
        before do
          allow(root_group).to receive(:domain_verification_available?).and_return(false)
        end

        it 'returns false' do
          expect(root_group.can_configure_enterprise_user_account_deletion?(owner)).to be(false)
        end
      end

      context 'when licensed feature is not available' do
        before do
          stub_licensed_features(prevent_enterprise_user_account_deletion: false)
        end

        it 'returns false' do
          expect(root_group.can_configure_enterprise_user_account_deletion?(owner)).to be(false)
        end
      end
    end

    context 'when self-managed' do
      it 'returns false' do
        expect(root_group.can_configure_enterprise_user_account_deletion?(owner)).to be(false)
      end
    end
  end

  describe '#prevent_enterprise_user_account_deletion?' do
    let(:root_group) { create(:group) }
    let(:owner) { create(:user) }

    before do
      root_group.add_owner(owner)
      stub_licensed_features(prevent_enterprise_user_account_deletion: true)
      allow(root_group).to receive(:domain_verification_available?).and_return(true)
    end

    context 'on SaaS', :saas do
      before do
        stub_saas_features(prevent_enterprise_user_account_deletion: true)
      end

      context 'when allow_enterprise_user_account_deletion is false' do
        before do
          root_group.namespace_settings.update!(allow_enterprise_user_account_deletion: false)
        end

        it 'returns true' do
          expect(root_group.prevent_enterprise_user_account_deletion?).to be(true)
        end
      end

      context 'when allow_enterprise_user_account_deletion is true' do
        before do
          root_group.namespace_settings.update!(allow_enterprise_user_account_deletion: true)
        end

        it 'returns false' do
          expect(root_group.prevent_enterprise_user_account_deletion?).to be(false)
        end
      end
    end

    context 'when self-managed' do
      it 'returns false' do
        expect(root_group.prevent_enterprise_user_account_deletion?).to be(false)
      end
    end

    context 'when licensed feature is not available' do
      before do
        stub_licensed_features(prevent_enterprise_user_account_deletion: false)
      end

      it 'returns false' do
        expect(root_group.prevent_enterprise_user_account_deletion?).to be(false)
      end
    end
  end

  describe 'allow_enterprise_user_account_deletion delegation' do
    let(:group) { create(:group) }

    it 'delegates allow_enterprise_user_account_deletion to namespace_settings' do
      expect(group.allow_enterprise_user_account_deletion).to eq(group.namespace_settings.allow_enterprise_user_account_deletion)
    end

    it 'delegates allow_enterprise_user_account_deletion= to namespace_settings' do
      group.allow_enterprise_user_account_deletion = false
      expect(group.namespace_settings.allow_enterprise_user_account_deletion).to be(false)
    end

    it 'delegates allow_enterprise_user_account_deletion? to namespace_settings' do
      expect(group.allow_enterprise_user_account_deletion?).to eq(group.namespace_settings.allow_enterprise_user_account_deletion?)
    end
  end

  describe '#mcp_server_enabled', feature_category: :mcp_server do
    let_it_be_with_refind(:group) { create(:group) }

    it 'delegates to namespace_settings' do
      group.namespace_settings.update!(mcp_server_enabled: true)
      expect(group.mcp_server_enabled).to be true
    end
  end

  describe '.with_mcp_server_enabled', feature_category: :mcp_server do
    let_it_be_with_refind(:group_on) { create(:group) }
    let_it_be_with_refind(:group_off) { create(:group) }
    let_it_be_with_refind(:group_nil) { create(:group) }

    before do
      group_on.namespace_settings.update!(mcp_server_enabled: true)
      group_off.namespace_settings.update!(mcp_server_enabled: false)
      group_nil.namespace_settings.update!(mcp_server_enabled: nil)
    end

    it 'returns only groups with mcp_server_enabled = true' do
      result = described_class.with_mcp_server_enabled
      expect(result).to include(group_on)
      expect(result).not_to include(group_off)
      expect(result).not_to include(group_nil)
    end
  end
end
