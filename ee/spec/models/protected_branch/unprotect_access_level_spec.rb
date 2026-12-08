# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ProtectedBranch::UnprotectAccessLevel, feature_category: :source_code_management do
  it_behaves_like 'protected branch access'
  it_behaves_like 'protected ref access allowed_access_levels', excludes: [Gitlab::Access::NO_ACCESS]
  it_behaves_like 'ee protected ref access'
  it_behaves_like 'ee protected branch access'

  describe '.with_other_rule_on_branch' do
    let_it_be_with_reload(:project) { create(:project) }
    let_it_be(:user) { create(:user) }

    def create_rule(protected_branch, **attributes)
      build(:protected_branch_unprotect_access_level, protected_branch: protected_branch, **attributes).tap do |rule|
        rule.save!(validate: false)
      end
    end

    def branch_with_user_rule
      create_rule(create(:protected_branch, project: project, default_access_level: false), user: user)
    end

    it "returns the user's rules on branches that have a rule for someone else", :aggregate_failures do
      with_role = branch_with_user_rule
      create_rule(with_role.protected_branch, access_level: Gitlab::Access::MAINTAINER)
      with_other_user = branch_with_user_rule
      create_rule(with_other_user.protected_branch, user: create(:user))
      with_group = branch_with_user_rule
      create_rule(with_group.protected_branch, group: create(:group))

      alone = branch_with_user_rule
      create_rule(create(:protected_branch, project: project, default_access_level: false),
        access_level: Gitlab::Access::MAINTAINER)
      twice = branch_with_user_rule
      create_rule(twice.protected_branch, user: user)

      expect(described_class.by_user(user).with_other_rule_on_branch)
        .to contain_exactly(with_role, with_other_user, with_group)
      expect(described_class.by_user(user)).to include(alone, twice)
    end
  end

  describe '.delete_all_keeping_last_rule_on_branch' do
    let_it_be_with_reload(:project) { create(:project) }
    let_it_be(:user) { create(:user) }

    let!(:protected_branch) { create(:protected_branch, project: project, default_access_level: false) }
    let!(:lone_branch) { create(:protected_branch, project: project, default_access_level: false) }
    let!(:rule) { create_rule(protected_branch, user: user) }
    let!(:lone_rule) { create_rule(lone_branch, user: user) }

    before do
      create_rule(protected_branch, access_level: Gitlab::Access::MAINTAINER)
    end

    def create_rule(protected_branch, **attributes)
      build(:protected_branch_unprotect_access_level, protected_branch: protected_branch, **attributes).tap do |rule|
        rule.save!(validate: false)
      end
    end

    it "deletes the rule that has another rule on its branch and keeps the branch's last rule" do
      expect { described_class.by_user(user).delete_all_keeping_last_rule_on_branch }
        .to change { described_class.by_user(user).pluck(:id) }
        .from(contain_exactly(rule.id, lone_rule.id)).to([lone_rule.id])
    end

    it 'skips the delete when the user has no rules' do
      user_without_rules = create(:user)

      recorder = ActiveRecord::QueryRecorder.new do
        described_class.by_user(user_without_rules).delete_all_keeping_last_rule_on_branch
      end

      expect(recorder.log.grep(/DELETE FROM "protected_branch_unprotect_access_levels"/)).to be_empty
    end

    it 'locks the branches before deleting' do
      recorder = ActiveRecord::QueryRecorder.new do
        described_class.by_user(user).delete_all_keeping_last_rule_on_branch
      end

      lock = recorder.log.index { |sql| sql.include?('FROM "protected_branches"') && sql.include?('FOR NO KEY UPDATE') }
      delete = recorder.log.index { |sql| sql.start_with?('DELETE FROM "protected_branch_unprotect_access_levels"') }

      expect(lock).to be < delete
    end
  end
end
