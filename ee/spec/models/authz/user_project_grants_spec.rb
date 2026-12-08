# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::UserProjectGrants, feature_category: :permissions do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:root) { create(:group) }
  let_it_be(:project) { create(:project, group: root) }
  let_it_be(:member_role) { create(:member_role, namespace: root) }
  let_it_be(:link_role) { create(:member_role, namespace: root) }

  # Custom roles are set directly, because only their IDs matter here.
  def with_role(record, role)
    record.update_column(:member_role_id, role&.id)
    record
  end

  # Also checks that the early check finds every custom role a grant carries, so a new source fails here.
  def grants_for(target = project)
    grants = described_class.new(user.id).for_projects([target.id]).fetch(target.id)

    if grants.any? { |grant| grant.member_role_id && grant.source != :project_share }
      expect(described_class.custom_role_outside_project_shares?(user.id)).to be(true)
    end

    grants.map { |grant| [grant.source, grant.access_level, grant.member_role_id] }
  end

  describe '.custom_role_outside_project_shares?' do
    subject(:custom_role) { described_class.custom_role_outside_project_shares?(user.id) }

    it { is_expected.to be(false) }

    it 'is true for a custom role on the user\'s membership' do
      with_role(root.add_developer(user), member_role)

      is_expected.to be(true)
    end

    it 'is true for a custom role on a group share into a group the user belongs to' do
      invited = create(:group)
      invited.add_developer(user)
      with_role(create(:group_group_link, shared_group: root, shared_with_group: invited), link_role)

      is_expected.to be(true)
    end

    it 'is false for a custom role only on a project share' do
      invited = create(:group)
      invited.add_developer(user)
      with_role(create(:project_group_link, project: project, group: invited), link_role)

      is_expected.to be(false)
    end
  end

  describe 'custom roles on group shares' do
    let_it_be(:invited) { create(:group) }

    where(:member_level, :link_level, :link_has_role, :expected_role) do
      Gitlab::Access::MAINTAINER | Gitlab::Access::DEVELOPER | true  | :link
      Gitlab::Access::REPORTER   | Gitlab::Access::DEVELOPER | true  | :member
      Gitlab::Access::DEVELOPER  | Gitlab::Access::DEVELOPER | false | nil
      Gitlab::Access::DEVELOPER  | Gitlab::Access::DEVELOPER | true  | :member
    end

    with_them do
      it 'follows the side with the lower access level, as Authz::MemberRoleInSharedResource does' do
        link = create(:group_group_link, shared_group: root, shared_with_group: invited, group_access: link_level)
        with_role(link, link_has_role ? link_role : nil)
        with_role(invited.add_member(user, member_level), member_role)

        role_id = { link: link_role.id, member: member_role.id }[expected_role]

        expect(grants_for).to contain_exactly([:group_share, [member_level, link_level].min, role_id])
      end
    end

    # members has no unique index on (user, source), so the invited group can have several rows for the user.
    it 'keeps a grant with its own custom role for each duplicate membership row' do
      create(:group_group_link, shared_group: root, shared_with_group: invited, group_access: Gitlab::Access::MAINTAINER)
      with_role(invited.add_member(user, Gitlab::Access::DEVELOPER), member_role)
      GroupMember.insert_all([{
        user_id: user.id, source_id: invited.id, source_type: 'Namespace', type: 'GroupMember',
        access_level: Gitlab::Access::REPORTER, notification_level: 3, member_role_id: link_role.id,
        member_namespace_id: invited.id
      }])

      expect(grants_for).to contain_exactly(
        [:group_share, Gitlab::Access::DEVELOPER, member_role.id],
        [:group_share, Gitlab::Access::REPORTER, link_role.id]
      )
    end
  end

  describe 'custom roles on project shares' do
    let_it_be(:invited_parent) { create(:group) }
    let_it_be(:invited) { create(:group, parent: invited_parent) }
    let_it_be(:other_project) { create(:project) }

    before_all do
      create(:project_group_link, project: other_project, group: invited, group_access: Gitlab::Access::DEVELOPER)
    end

    it 'takes the custom role from a direct membership of the invited group' do
      with_role(invited.add_reporter(user), member_role)

      expect(grants_for(other_project)).to contain_exactly([:project_share, Gitlab::Access::REPORTER, member_role.id])
    end

    it 'takes no custom role from inherited members of the invited group' do
      with_role(invited_parent.add_reporter(user), member_role)

      expect(grants_for(other_project)).to contain_exactly([:project_share, Gitlab::Access::REPORTER, nil])
    end

    it 'keeps the custom role of a Minimal Access member of the invited group without granting access' do
      with_role(create(:group_member, :minimal_access, group: invited, user: user), member_role)

      expect(grants_for(other_project)).to contain_exactly([:project_share, Gitlab::Access::MINIMAL_ACCESS,
        member_role.id])
      expect(described_class.new(user.id).max_access_levels([other_project.id]))
        .to eq(other_project.id => Gitlab::Access::NO_ACCESS)
    end
  end
end
