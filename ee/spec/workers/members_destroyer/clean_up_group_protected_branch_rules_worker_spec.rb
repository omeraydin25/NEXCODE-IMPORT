# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MembersDestroyer::CleanUpGroupProtectedBranchRulesWorker, feature_category: :groups_and_projects do
  include NonExistingRecordsHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:sub_group) { create(:group, parent: group) }
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be_with_reload(:sub_project) { create(:project, group: sub_group) }

  let(:group_id) { group.id }
  let(:user_id) { user.id }

  subject do
    described_class.new.perform(group_id, user_id)
  end

  describe '#perform' do
    context 'when member has protected branch rules in projects or sub-projects' do
      let!(:protected_branches) do
        list = create_list(:protected_branch, 2, project: project)
        list << create(:protected_branch, project: sub_project) # 3 protected branches are created
      end

      it 'deletes all associated merge_access_levels' do
        create_merge_access_levels

        expect { subject }
          .to change { ProtectedBranch::MergeAccessLevel.count }.by(-3)
      end

      it 'deletes all associated push_access_levels' do
        create_push_access_levels

        expect { subject }
          .to change { ProtectedBranch::PushAccessLevel.count }.by(-3)
      end

      it 'deletes associated unprotect_access_levels on branches that have another unprotect rule' do
        protected_branches.each do |protected_branch|
          protected_branch.unprotect_access_levels.create!(access_level: Gitlab::Access::MAINTAINER)
        end
        create_unprotect_access_levels

        expect { subject }
          .to change { ProtectedBranch::UnprotectAccessLevel.by_user(user).count }.by(-3)
          .and not_change { ProtectedBranch::UnprotectAccessLevel.count - ProtectedBranch::UnprotectAccessLevel.by_user(user).count }
      end

      it "keeps an unprotect_access_level that is the branch's only unprotect rule" do
        create_unprotect_access_levels

        expect { subject }
          .not_to change { ProtectedBranch::UnprotectAccessLevel.count }
      end

      it 'skips projects in the group that have no protected branches' do
        create(:project, group: group)
        create_merge_access_levels

        expect { subject }
          .to change { ProtectedBranch::MergeAccessLevel.count }.by(-3)
      end

      context 'when user is still a project member' do
        let!(:project_membership) { project.add_developer(user) }

        it 'does not delete associated merge_access_levels in the projects' do
          create_merge_access_levels

          expect { subject }
            .to change { ProtectedBranch::MergeAccessLevel.count }.by(-1)
          # -1 because sub_project access should still be deleted
        end

        it 'does not delete associated the push_access_levels in the projects' do
          create_push_access_levels

          expect { subject }
            .to change { ProtectedBranch::PushAccessLevel.count }.by(-1)
        end

        it 'does not delete associated unprotect_access_levels in the projects' do
          protected_branches.each do |protected_branch|
            protected_branch.unprotect_access_levels.create!(access_level: Gitlab::Access::MAINTAINER)
          end
          create_unprotect_access_levels

          expect { subject }
            .to change { ProtectedBranch::UnprotectAccessLevel.count }.by(-1)
        end
      end

      it 'does not run more queries for more projects in the group' do
        create_merge_access_levels
        control = ActiveRecord::QueryRecorder.new { described_class.new.perform(group_id, user_id) }

        create_list(:project, 3, group: sub_group)
        create_merge_access_levels

        expect { subject }.not_to exceed_query_limit(control)
      end

      it 'does not delete rules in projects outside the group' do
        other_branch = create(:protected_branch, project: create(:project))
        save_access_level(build(:protected_branch_merge_access_level, protected_branch: other_branch, user: user))
        create_merge_access_levels

        expect { subject }
          .to change { ProtectedBranch::MergeAccessLevel.count }.by(-3)
      end

      it 'does not delete rules on group protected branches' do
        group_branch = create(:protected_branch, :group_level, group: Group.find(group.id))
        save_access_level(build(:protected_branch_merge_access_level, protected_branch: group_branch, user: user))
        create_merge_access_levels

        expect { subject }
          .to change { ProtectedBranch::MergeAccessLevel.count }.by(-3)
      end

      it 'does not delete rules when the user can still access every project' do
        project.add_developer(user)
        sub_project.add_developer(user)
        create_merge_access_levels

        expect { subject }.not_to change { ProtectedBranch::MergeAccessLevel.count }
      end

      it 'does not delete anything when the user only has rules on group protected branches' do
        group_branch = create(:protected_branch, :group_level, group: Group.find(group.id))
        save_access_level(build(:protected_branch_merge_access_level, protected_branch: group_branch, user: user))

        expect { subject }.not_to change { ProtectedBranch::MergeAccessLevel.count }
      end

      it 'does not delete anything when the user only has rules in projects outside the group' do
        other_branch = create(:protected_branch, project: create(:project))
        save_access_level(build(:protected_branch_merge_access_level, protected_branch: other_branch, user: user))

        expect { subject }.not_to change { ProtectedBranch::MergeAccessLevel.count }
      end

      it 'checks access in batches of rules' do
        stub_const("#{described_class}::BATCH_SIZE", 2)
        create_merge_access_levels

        allow(User).to receive(:find_by_id).with(user_id).and_return(user)
        expect(user).to receive(:max_member_access_for_project_ids).twice.and_call_original

        expect { subject }
          .to change { ProtectedBranch::MergeAccessLevel.count }.by(-3)
      end

      describe 'checks if resource exists' do
        shared_examples 'when a resource does not exist' do
          it 'does not run #destroy_protected_branches_access' do
            worker_instance = described_class.new

            expect(worker_instance).not_to receive(:destroy_protected_branches_access)

            worker_instance.perform(group_id, user_id)
          end
        end

        context 'when group_id does not exist' do
          let(:group_id) { non_existing_record_id }

          it_behaves_like 'when a resource does not exist'
        end

        context 'when user_id does not exist' do
          let(:user_id) { non_existing_record_id }

          it_behaves_like 'when a resource does not exist'
        end
      end

      def create_merge_access_levels
        protected_branches.each do |protected_branch|
          access_level = build(:protected_branch_merge_access_level, protected_branch: protected_branch, user: user)
          save_access_level(access_level)
        end
      end

      def create_push_access_levels
        protected_branches.each do |protected_branch|
          access_level = build(:protected_branch_push_access_level, protected_branch: protected_branch, user: user)
          save_access_level(access_level)
        end
      end

      def create_unprotect_access_levels
        protected_branches.each do |protected_branch|
          access_level = build(:protected_branch_unprotect_access_level, protected_branch: protected_branch, user: user)
          save_access_level(access_level)
        end
      end

      def save_access_level(access_level)
        access_level.save!(validate: false) # Need to be able to create without memberships
        access_level
      end
    end
  end
end
