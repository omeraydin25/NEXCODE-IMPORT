# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::UserAccess, :clean_gitlab_redis_cache, feature_category: :permissions do
  include ExternalAuthorizationServiceHelpers
  include AdminModeHelper

  let_it_be_with_reload(:user) { create(:user) }

  subject(:access) { described_class.new(user, container: project) }

  # Requires `project` to be defined by the including context.
  shared_context 'with GitHub continuous sync' do
    let(:authority_state) { :provider_canonical }

    before do
      stub_feature_flags(github_continuous_import_enforcement: true)
      project.update!(import_type: 'github')
      create(:import_sync_repository, project: project, authority_state: authority_state)
      project.association(:import_sync_repository).reset
    end
  end

  describe '#can_push_to_branch?' do
    describe 'push to empty project' do
      let_it_be_with_reload(:project) { create(:project_empty_repo) }

      it 'returns false when the external service denies access' do
        project.add_maintainer(user)
        external_service_deny_access(user, project)

        expect(access.can_push_to_branch?('master')).to be_falsey
      end
    end
  end

  describe '#can_run_pipeline_on_branch?' do
    let_it_be_with_reload(:project) { create(:project, :small_repo, :in_group) }

    context 'when user is a security policy bot' do
      let_it_be(:user) { create(:user, :security_policy_bot) }

      before_all do
        project.add_guest(user)
      end

      it 'returns true when user has create_bot_pipeline permission' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(true)
      end

      it 'does not change can_update_branch? behavior' do
        expect(access.can_update_branch?('master')).to be(false)
      end

      context 'on a branch with a protected-branch rule' do
        let_it_be_with_reload(:protected_branch) { create(:protected_branch, project: project, name: 'protected') }

        it 'allows the security policy bot via :create_bot_pipeline' do
          expect(access.can_run_pipeline_on_branch?('protected')).to be(true)
        end
      end
    end

    context 'when user is a regular guest' do
      before_all do
        project.add_guest(user)
      end

      it 'returns false' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(false)
      end

      context 'on a branch with a protected-branch rule' do
        let_it_be_with_reload(:protected_branch) { create(:protected_branch, project: project, name: 'protected') }

        it 'denies a regular guest' do
          expect(access.can_run_pipeline_on_branch?('protected')).to be(false)
        end
      end
    end
  end

  describe '#can_run_pipeline_on_branch? with GitHub continuous sync' do
    let_it_be_with_reload(:project) { create(:project, :small_repo, :in_group) }

    include_context 'with GitHub continuous sync'

    context 'when the user is a developer' do
      before_all do
        project.add_developer(user)
      end

      it 'does not let the user push, so pushes stay blocked' do
        expect(access.can_push_to_branch?('master')).to be(false)
      end

      it 'allows running a pipeline on an unprotected branch' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(true)
      end

      it 'does not change can_update_branch? behavior' do
        expect(access.can_update_branch?('master')).to be(false)
      end

      context 'with a branch only maintainers can push to' do
        before do
          create(:protected_branch, :maintainers_can_push, :maintainers_can_merge, project: project, name: 'release')
        end

        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_branch?('release')).to be(false)
        end
      end

      context 'with a branch developers can push to' do
        before do
          create(:protected_branch, :developers_can_push, project: project, name: 'release')
        end

        it 'allows running a pipeline' do
          expect(access.can_run_pipeline_on_branch?('release')).to be(true)
        end
      end

      context 'with a branch no one can push to' do
        before do
          create(:protected_branch, :no_one_can_push, :no_one_can_merge, project: project, name: 'release')
        end

        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_branch?('release')).to be(false)
        end
      end
    end

    context 'with a branch only instance admins can push to' do
      before_all do
        project.add_developer(user)
      end

      before do
        create(:protected_branch, project: project, name: 'release', default_push_level: false,
          default_merge_level: false, push_access_levels_attributes: [{ access_level: Gitlab::Access::ADMIN }],
          merge_access_levels_attributes: [{ access_level: Gitlab::Access::NO_ACCESS }])
      end

      it 'denies running a pipeline for a developer' do
        expect(access.can_run_pipeline_on_branch?('release')).to be(false)
      end

      context 'when the user is an instance admin' do
        let_it_be(:user) { create(:admin) }

        # A member, so that only the admin mode check decides the result.
        before_all do
          project.add_developer(user)
        end

        context 'when admin mode is enabled' do
          before do
            enable_admin_mode!(user)
          end

          it 'allows running a pipeline' do
            expect(access.can_run_pipeline_on_branch?('release')).to be(true)
          end
        end

        context 'when admin mode is not enabled' do
          it 'denies running a pipeline' do
            expect(access.can_run_pipeline_on_branch?('release')).to be(false)
          end
        end
      end
    end

    context 'with a branch only a specific user can push to' do
      let_it_be(:other_user) { create(:user) }

      before_all do
        project.add_developer(user)
        project.add_developer(other_user)
      end

      before do
        stub_licensed_features(protected_refs_for_users: true)

        create(:protected_branch, project: project, name: 'release', default_push_level: false,
          default_merge_level: false, push_access_levels_attributes: [{ user_id: other_user.id }],
          merge_access_levels_attributes: [{ access_level: Gitlab::Access::NO_ACCESS }])
      end

      it 'denies running a pipeline for another developer' do
        expect(access.can_run_pipeline_on_branch?('release')).to be(false)
      end

      it 'allows running a pipeline for the user' do
        expect(described_class.new(other_user, container: project).can_run_pipeline_on_branch?('release')).to be(true)
      end
    end

    context 'when the user is a maintainer on a maintainers-only protected branch' do
      before_all do
        project.add_maintainer(user)
      end

      before do
        create(:protected_branch, :maintainers_can_push, project: project, name: 'release')
      end

      it 'allows running a pipeline' do
        expect(access.can_run_pipeline_on_branch?('release')).to be(true)
      end
    end

    context 'when the user is a reporter' do
      before_all do
        project.add_reporter(user)
      end

      it 'denies running a pipeline' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(false)
      end
    end

    context 'when the user is a guest' do
      before_all do
        project.add_guest(user)
      end

      it 'denies running a pipeline' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(false)
      end
    end

    context 'when the user has no access to the project' do
      it 'denies running a pipeline' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(false)
      end
    end

    context 'when the user is anonymous' do
      let(:user) { nil }

      it 'denies running a pipeline' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(false)
      end
    end

    context 'when the feature flag is disabled' do
      before_all do
        project.add_reporter(user)
      end

      before do
        stub_feature_flags(github_continuous_import_enforcement: false)
      end

      it 'keeps the regular rules' do
        expect(access.can_run_pipeline_on_branch?('master')).to be(false)
      end
    end

    context 'when the project is not read-only anymore' do
      let(:authority_state) { :gitlab_canonical }

      before_all do
        project.add_developer(user)
      end

      it 'uses the regular rules' do
        expect(access.can_push_to_branch?('master')).to be(true)
        expect(access.can_run_pipeline_on_branch?('master')).to be(true)
      end
    end
  end

  describe '#can_manage_pipeline_on_branch?' do
    let_it_be_with_reload(:project) { create(:project, :small_repo, :in_group) }

    context 'without GitHub continuous sync' do
      before_all do
        project.add_developer(user)
      end

      it 'matches can_update_branch?' do
        expect(access.can_manage_pipeline_on_branch?('master')).to eq(access.can_update_branch?('master'))
        expect(access.can_manage_pipeline_on_branch?('master')).to be(true)
      end

      context 'when the user is a security policy bot' do
        let_it_be(:user) { create(:user, :security_policy_bot) }

        before_all do
          project.add_guest(user)
        end

        it 'does not get the bot pipeline fallback' do
          expect(access.can_manage_pipeline_on_branch?('master')).to be(false)
        end
      end
    end

    context 'with GitHub continuous sync' do
      include_context 'with GitHub continuous sync'

      context 'when the user is a developer' do
        before_all do
          project.add_developer(user)
        end

        it 'allows managing a pipeline on an unprotected branch' do
          expect(access.can_manage_pipeline_on_branch?('master')).to be(true)
        end

        it 'keeps pushes blocked' do
          expect(access.can_push_to_branch?('master')).to be(false)
          expect(access.can_update_branch?('master')).to be(false)
        end

        context 'with a branch only maintainers can push to' do
          before do
            create(:protected_branch, :maintainers_can_push, :maintainers_can_merge, project: project, name: 'release')
          end

          it 'denies managing a pipeline' do
            expect(access.can_manage_pipeline_on_branch?('release')).to be(false)
          end
        end
      end

      context 'when the user is a reporter' do
        before_all do
          project.add_reporter(user)
        end

        it 'denies managing a pipeline' do
          expect(access.can_manage_pipeline_on_branch?('master')).to be(false)
        end
      end

      context 'when the user is not a member' do
        it 'denies managing a pipeline' do
          expect(access.can_manage_pipeline_on_branch?('master')).to be(false)
        end
      end

      context 'when the user is anonymous' do
        let(:user) { nil }

        it 'denies managing a pipeline' do
          expect(access.can_manage_pipeline_on_branch?('master')).to be(false)
        end
      end

      context 'when the authority state is gitlab_canonical' do
        let(:authority_state) { :gitlab_canonical }

        before_all do
          project.add_developer(user)
        end

        it 'uses the regular rules' do
          expect(access.can_manage_pipeline_on_branch?('master')).to be(true)
        end
      end
    end
  end

  describe '#can_run_pipeline_on_tag?' do
    let_it_be_with_reload(:project) { create(:project, :small_repo, :in_group) }

    context 'without GitHub continuous sync' do
      before_all do
        project.add_developer(user)
      end

      it 'matches can_create_tag?' do
        expect(access.can_run_pipeline_on_tag?('v1.0')).to eq(access.can_create_tag?('v1.0'))
        expect(access.can_run_pipeline_on_tag?('v1.0')).to be(true)
      end

      context 'with a tag only maintainers can create' do
        before do
          create(:protected_tag, :maintainers_can_create, project: project, name: 'v1.0')
        end

        it 'matches can_create_tag?' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
          expect(access.can_create_tag?('v1.0')).to be(false)
        end
      end
    end

    context 'with GitHub continuous sync' do
      include_context 'with GitHub continuous sync'

      context 'when the user is a developer' do
        before_all do
          project.add_developer(user)
        end

        it 'does not let the user create tags, so tag creation stays blocked' do
          expect(access.can_create_tag?('v1.0')).to be(false)
        end

        it 'allows running a pipeline on an unprotected tag' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(true)
        end

        context 'with a tag only maintainers can create' do
          before do
            create(:protected_tag, :maintainers_can_create, project: project, name: 'v1.0')
          end

          it 'denies running a pipeline' do
            expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
          end
        end

        context 'with a tag developers can create' do
          before do
            create(:protected_tag, :developers_can_create, project: project, name: 'v1.0')
          end

          it 'allows running a pipeline' do
            expect(access.can_run_pipeline_on_tag?('v1.0')).to be(true)
          end
        end

        context 'with a tag no one can create' do
          before do
            create(:protected_tag, :no_one_can_create, project: project, name: 'v1.0')
          end

          it 'denies running a pipeline' do
            expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
          end
        end
      end

      context 'when the user is a maintainer on a maintainers-only protected tag' do
        before_all do
          project.add_maintainer(user)
        end

        before do
          create(:protected_tag, :maintainers_can_create, project: project, name: 'v1.0')
        end

        it 'allows running a pipeline' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(true)
        end
      end

      context 'when the user is a reporter' do
        before_all do
          project.add_reporter(user)
        end

        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
        end
      end

      context 'when the user is a guest' do
        before_all do
          project.add_guest(user)
        end

        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
        end
      end

      context 'when the user has no access to the project' do
        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
        end
      end

      context 'when the user is anonymous' do
        let(:user) { nil }

        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
        end
      end

      context 'when the user is blocked' do
        let_it_be(:user) { create(:user, :blocked) }

        before_all do
          project.add_developer(user)
        end

        it 'denies running a pipeline' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
        end
      end

      context 'when the feature flag is disabled' do
        before_all do
          project.add_reporter(user)
        end

        before do
          stub_feature_flags(github_continuous_import_enforcement: false)
        end

        it 'keeps the regular rules' do
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(false)
        end
      end

      context 'when the project is not read-only anymore' do
        let(:authority_state) { :gitlab_canonical }

        before_all do
          project.add_developer(user)
        end

        it 'uses the regular rules' do
          expect(access.can_create_tag?('v1.0')).to be(true)
          expect(access.can_run_pipeline_on_tag?('v1.0')).to be(true)
        end
      end
    end
  end

  describe '#can_delete_branch?' do
    context 'when a user has custom roles with `admin_protected_branch` assigned' do
      let_it_be_with_reload(:project) { create(:project, :small_repo, :in_group) }

      let_it_be(:role) { create(:member_role, :developer, :admin_protected_branch, namespace: project.group) }
      let_it_be(:project_member) do
        create(:project_member, :developer, member_role: role, user: user, project: project)
      end

      describe 'delete protected branch' do
        let_it_be_with_reload(:branch) { create(:protected_branch, project: project, name: "test") }

        context 'when custom roles is enabled' do
          before do
            stub_licensed_features(custom_roles: true)
          end

          it 'returns true' do
            expect(access.can_delete_branch?(branch.name)).to be(true)
          end
        end

        context 'when custom roles is disabled' do
          before do
            stub_licensed_features(custom_roles: false)
          end

          it 'returns false' do
            expect(access.can_delete_branch?(branch.name)).to be(false)
          end
        end
      end
    end
  end
end
