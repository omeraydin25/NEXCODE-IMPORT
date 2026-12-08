# frozen_string_literal: true

require 'spec_helper'

RSpec.describe EE::Projects::Settings::BranchRulesHelper, feature_category: :source_code_management do
  include Devise::Test::ControllerHelpers

  let_it_be(:project) { create(:project) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
  let_it_be(:user) { create(:user) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
  let_it_be(:group) { build_stubbed(:group) }
  let_it_be(:user_namespace) { build_stubbed(:user_namespace) }

  before do
    allow(helper).to receive(:current_user).and_return(user)
  end

  describe '#group_protected_branches_licensed_and_can_admin?' do
    let(:root_ancestor) { group }
    let(:group_protected_branches_licensed) { true }
    let(:can_admin_group) { true }

    subject { helper.group_protected_branches_licensed_and_can_admin?(project) }

    before do
      stub_licensed_features(group_protected_branches: group_protected_branches_licensed)
      allow(project).to receive(:root_ancestor).and_return(root_ancestor)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :admin_group, group).and_return(can_admin_group)
    end

    it { is_expected.to be(true) }

    context 'when project has no group' do
      let(:root_ancestor) { user_namespace }

      it { is_expected.to be(false) }
    end

    context 'when group_protected_branches is not licensed' do
      let(:group_protected_branches_licensed) { false }

      it { is_expected.to be(false) }
    end

    context 'when user cannot admin_group' do
      let(:can_admin_group) { false }

      it { is_expected.to be(false) }
    end
  end

  describe '#group_branch_rules_path' do
    let(:root_ancestor) { group }
    let(:group_repo_settings_path_with_anchor) do
      group_settings_repository_path(group, anchor: 'js-protected-branches-settings')
    end

    subject { helper.group_branch_rules_path(project) }

    before do
      allow(project).to receive(:root_ancestor).and_return(root_ancestor)
    end

    it { is_expected.to eq(group_repo_settings_path_with_anchor) }

    context 'when project has no group' do
      let(:root_ancestor) { user_namespace }

      it { is_expected.to eq('') }
    end
  end

  describe '#branch_rules_data' do
    subject(:data) { helper.branch_rules_data(project) }

    context 'when features are licensed' do
      before do
        stub_licensed_features(
          external_status_checks: true,
          merge_request_approvers: true,
          code_owner_approval_required: true,
          protected_refs_for_users: true,
          custom_roles: true
        )
      end

      context 'when user has permission to view the features' do
        before do
          allow(helper).to receive(:can?).and_return(true)
        end

        it 'returns branch rules data with all features shown' do
          expect(data).to match({
            project_path: project.full_path,
            protected_branches_path: project_settings_repository_path(project,
              anchor: 'js-protected-branches-settings'),
            branch_rules_path: project_settings_repository_path(project, anchor: 'branch-rules'),
            branches_path: project_branches_path(project),
            show_status_checks: 'true',
            show_approvers: 'true',
            show_code_owners: 'true',
            show_enterprise_access_levels: 'true',
            custom_roles_licensed: 'true',
            allow_multi_rule: 'false',
            can_edit: 'true',
            project_id: project.id,
            rules_path: expose_path(api_v4_projects_approval_rules_path(id: project.id)),
            can_update_protected_branches: 'true',
            can_delete_custom_branch_rule: 'true',
            can_read_protected_branches: 'true',
            can_read_squash_option: 'true',
            can_update_squash_option: 'true',
            can_admin_group_protected_branches: 'false',
            group_settings_repository_path: '',
            security_policies_path: project_security_policies_path(project)
          })
        end
      end

      context 'when user does not have permission to view the features' do
        before do
          allow(helper).to receive(:can?).and_return(false)
        end

        it 'returns branch rules data with all gated features hidden' do
          expect(data).to match({
            project_path: project.full_path,
            protected_branches_path: project_settings_repository_path(project,
              anchor: 'js-protected-branches-settings'),
            branch_rules_path: project_settings_repository_path(project, anchor: 'branch-rules'),
            branches_path: project_branches_path(project),
            show_status_checks: 'false',
            show_approvers: 'false',
            show_code_owners: 'true',
            show_enterprise_access_levels: 'true',
            custom_roles_licensed: 'true',
            allow_multi_rule: 'false',
            can_edit: 'false',
            project_id: project.id,
            rules_path: expose_path(api_v4_projects_approval_rules_path(id: project.id)),
            can_update_protected_branches: 'false',
            can_delete_custom_branch_rule: 'false',
            can_read_protected_branches: 'false',
            can_read_squash_option: 'false',
            can_update_squash_option: 'false',
            can_admin_group_protected_branches: 'false',
            group_settings_repository_path: '',
            security_policies_path: project_security_policies_path(project)
          })
        end
      end

      context 'when custom_roles is not licensed' do
        before do
          stub_licensed_features(custom_roles: false)
          allow(helper).to receive(:can?).and_return(true)
        end

        it { is_expected.to include(custom_roles_licensed: 'false') }
      end

      context 'when project has no root ancestor' do
        before do
          allow(project).to receive(:root_ancestor).and_return(nil)
          allow(helper).to receive(:can?).and_return(true)
        end

        it { is_expected.to include(custom_roles_licensed: '') }
      end

      describe 'show_status_checks' do
        context 'when user is a developer' do
          let_it_be(:developer) { create(:user, developer_of: project) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership

          before do
            allow(helper).to receive(:current_user).and_return(developer)
          end

          it { is_expected.to include(show_status_checks: 'false') }
        end

        context 'when user is a maintainer' do
          before_all do
            project.add_maintainer(user)
          end

          it { is_expected.to include(show_status_checks: 'true') }
        end

        context 'when user is a guest with manage_merge_request_settings custom role' do
          # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
          let_it_be(:custom_role_group, freeze: false) { create(:group) }
          let_it_be(:custom_role_project, freeze: false) { create(:project, group: custom_role_group) }
          let_it_be(:custom_role_project_member, freeze: false) do
            create(:project_member, :guest, user: user, project: custom_role_project)
          end
          # rubocop:enable RSpec/FactoryBot/AvoidCreate

          subject(:data) { helper.branch_rules_data(custom_role_project) }

          before do
            create(:member_role, :guest, :manage_merge_request_settings, namespace: custom_role_group, # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
              members: [custom_role_project_member])
          end

          it { is_expected.to include(show_status_checks: 'true') }
        end
      end

      describe 'show_approvers' do
        context 'when user is not a member' do
          let_it_be(:non_member) { create(:user) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership

          before do
            allow(helper).to receive(:current_user).and_return(non_member)
          end

          it { is_expected.to include(show_approvers: 'false') }
        end

        context 'when user is a developer' do
          before_all do
            project.add_developer(user)
          end

          it { is_expected.to include(show_approvers: 'false') }
        end

        context 'when user is a maintainer' do
          before_all do
            project.add_maintainer(user)
          end

          it { is_expected.to include(show_approvers: 'true') }
        end

        context 'when user is a guest with manage_merge_request_settings custom role' do
          # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
          let_it_be(:custom_role_group, freeze: false) { create(:group) }
          let_it_be(:custom_role_project, freeze: false) { create(:project, group: custom_role_group) }
          let_it_be(:custom_role_project_member, freeze: false) do
            create(:project_member, :guest, user: user, project: custom_role_project)
          end
          # rubocop:enable RSpec/FactoryBot/AvoidCreate

          subject(:data) { helper.branch_rules_data(custom_role_project) }

          before do
            create(:member_role, :guest, :manage_merge_request_settings, namespace: custom_role_group, # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
              members: [custom_role_project_member])
          end

          it { is_expected.to include(show_approvers: 'true') }
        end

        context 'when merge_request_approvers is not licensed but user has manage_merge_request_settings' do
          before_all do
            project.add_maintainer(user)
          end

          before do
            stub_licensed_features(
              external_status_checks: true,
              merge_request_approvers: false,
              code_owner_approval_required: true,
              protected_refs_for_users: true,
              custom_roles: true
            )
          end

          it { is_expected.to include(show_approvers: 'false') }
        end
      end
    end

    describe 'can_read_protected_branches' do
      context 'when user is a developer' do
        before_all do
          project.add_developer(user)
        end

        it { is_expected.to include(can_read_protected_branches: 'false') }
      end

      context 'when user is a maintainer' do
        before_all do
          project.add_maintainer(user)
        end

        it { is_expected.to include(can_read_protected_branches: 'true') }
      end

      context 'when user is a guest with manage_merge_request_settings custom role' do
        # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
        let_it_be(:custom_role_group, freeze: false) { create(:group) }
        let_it_be(:custom_role_project, freeze: false) { create(:project, group: custom_role_group) }
        let_it_be(:custom_role_project_member, freeze: false) do
          create(:project_member, :guest, user: user, project: custom_role_project)
        end
        # rubocop:enable RSpec/FactoryBot/AvoidCreate

        subject(:data) { helper.branch_rules_data(custom_role_project) }

        before do
          stub_licensed_features(custom_roles: true, merge_request_approvers: true)
          create(:member_role, :guest, :manage_merge_request_settings, namespace: custom_role_group, # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
            members: [custom_role_project_member])
        end

        it { is_expected.to include(show_approvers: 'true', can_read_protected_branches: 'false') }
      end
    end

    describe 'can_delete_custom_branch_rule' do
      # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
      let_it_be(:custom_role_group, freeze: false) { create(:group) }
      let_it_be(:custom_role_project, freeze: false) { create(:project, group: custom_role_group) }
      let_it_be(:custom_role_user, freeze: false) { create(:user) }
      let_it_be(:custom_role_project_member, freeze: false) do
        create(:project_member, :guest, user: custom_role_user, project: custom_role_project)
      end
      # rubocop:enable RSpec/FactoryBot/AvoidCreate

      subject(:data) { helper.branch_rules_data(custom_role_project) }

      before do
        stub_licensed_features(custom_roles: true, external_status_checks: true, merge_request_approvers: true)
        allow(helper).to receive(:current_user).and_return(custom_role_user)
      end

      context 'when user is a maintainer' do
        before_all do
          custom_role_project.add_maintainer(custom_role_user)
        end

        it { is_expected.to include(can_delete_custom_branch_rule: 'true') }
      end

      context 'when user is a guest with admin_protected_branch custom role' do
        before do
          create(:member_role, :guest, admin_protected_branch: true, namespace: custom_role_group, # rubocop:disable RSpec/FactoryBot/AvoidCreate -- build_stubbed cannot be used with real policy checks that require DB-persisted membership
            members: [custom_role_project_member])
        end

        it { is_expected.to include(can_delete_custom_branch_rule: 'false') }
      end
    end

    context 'when features are not licensed' do
      before do
        stub_licensed_features(
          external_status_checks: false,
          merge_request_approvers: false,
          code_owner_approval_required: false,
          protected_refs_for_users: false,
          custom_roles: true
        )
      end

      context 'when user has permission to view the features' do
        before do
          allow(helper).to receive(:can?).and_return(true)
        end

        it 'returns branch rules data with all gated features hidden' do
          expect(data).to match({
            project_path: project.full_path,
            protected_branches_path: project_settings_repository_path(project,
              anchor: 'js-protected-branches-settings'),
            branch_rules_path: project_settings_repository_path(project, anchor: 'branch-rules'),
            branches_path: project_branches_path(project),
            show_status_checks: 'false',
            show_approvers: 'false',
            show_code_owners: 'false',
            show_enterprise_access_levels: 'false',
            custom_roles_licensed: 'true',
            allow_multi_rule: 'false',
            can_edit: 'true',
            project_id: project.id,
            rules_path: expose_path(api_v4_projects_approval_rules_path(id: project.id)),
            can_update_protected_branches: 'true',
            can_delete_custom_branch_rule: 'true',
            can_read_protected_branches: 'true',
            can_read_squash_option: 'true',
            can_update_squash_option: 'true',
            can_admin_group_protected_branches: 'false',
            group_settings_repository_path: '',
            security_policies_path: project_security_policies_path(project)
          })
        end
      end

      context 'when user does not have permission to view the features' do
        before do
          allow(helper).to receive(:can?).and_return(false)
        end

        it 'returns branch rules data with all gated features hidden' do
          expect(data).to match({
            project_path: project.full_path,
            protected_branches_path: project_settings_repository_path(project,
              anchor: 'js-protected-branches-settings'),
            branch_rules_path: project_settings_repository_path(project, anchor: 'branch-rules'),
            branches_path: project_branches_path(project),
            show_status_checks: 'false',
            show_approvers: 'false',
            show_code_owners: 'false',
            show_enterprise_access_levels: 'false',
            custom_roles_licensed: 'true',
            allow_multi_rule: 'false',
            can_edit: 'false',
            project_id: project.id,
            rules_path: expose_path(api_v4_projects_approval_rules_path(id: project.id)),
            can_update_protected_branches: 'false',
            can_delete_custom_branch_rule: 'false',
            can_read_protected_branches: 'false',
            can_read_squash_option: 'false',
            can_update_squash_option: 'false',
            can_admin_group_protected_branches: 'false',
            group_settings_repository_path: '',
            security_policies_path: project_security_policies_path(project)
          })
        end
      end
    end

    context 'when project has a group' do
      let_it_be(:group) { build_stubbed(:group) }
      let_it_be(:project_with_group) { build_stubbed(:project, group: group) }

      subject(:data) { helper.branch_rules_data(project_with_group) }

      before do
        allow(helper).to receive(:can?).and_return(false)
      end

      it 'includes group settings repository path' do
        expect(data[:group_settings_repository_path]).to eq(
          group_settings_repository_path(group, anchor: 'js-protected-branches-settings')
        )
      end
    end
  end
end
