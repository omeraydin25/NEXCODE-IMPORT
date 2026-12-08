# frozen_string_literal: true

require 'spec_helper'

# The EE services that change memberships, with both groups' old Sidekiq refreshes off, so the database triggers and
# the refresh queue are all that keep project_authorizations right.
RSpec.describe Authz::ProjectAuthorizations::RefreshService, 'with the real EE services', :aggregate_failures,
  feature_category: :permissions do
  include_context 'with only the refresh queue writing project authorizations'

  let_it_be(:owner) { create(:user) }
  let_it_be(:root) { create(:group, owners: owner) }
  let_it_be(:subgroup) { create(:group, parent: root) }
  let_it_be(:other) { create(:group, parent: root) }
  let_it_be(:sub_project) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project, group: other) }
  let_it_be(:awaiting_user) { create(:user) }
  let_it_be(:synced_user) { create(:user, developer_of: other) }

  let(:users) { [owner, awaiting_user, synced_user] }

  before_all do
    create(:group_member, :awaiting, :developer, group: subgroup, user: awaiting_user)
  end

  it 'activates an awaiting member' do
    expect(project_ids_of(awaiting_user)).to be_empty

    refresh_through_queue do
      Members::ActivateService.for_users(root, users: [awaiting_user]).execute(current_user: owner)
    end

    expect(project_ids_of(awaiting_user)).to contain_exactly(sub_project.id)
  end

  it 'syncs group memberships from group links, adding one and removing another' do
    group_links = [create(:saml_group_link, group: subgroup, access_level: Gitlab::Access::REPORTER)]

    refresh_through_queue do
      Groups::SyncService.new(root, synced_user, group_links: group_links, manage_group_ids: [subgroup.id, other.id])
        .execute
    end

    expect(stored_authorizations([synced_user]))
      .to contain_exactly([synced_user.id, sub_project.id, Gitlab::Access::REPORTER])
  end
end
