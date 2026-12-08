# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::LinkedGroups::BackfillUsersService, feature_category: :organization do
  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
  let_it_be(:organization) { create(:organization) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:linked_group) { create(:group, owners: owner, organization: default_organization) }
  let_it_be(:subgroup) { create(:group, parent: linked_group) }
  let_it_be(:project) { create(:project, group: subgroup) }

  let_it_be(:group_user) { create(:user) }
  let_it_be(:subgroup_user) { create(:user) }
  let_it_be(:project_user) { create(:user) }
  let_it_be(:outside_user) { create(:user) }

  subject(:execute) { described_class.new(organization).execute }

  before_all do
    # The members join before the link, so only the backfill adds them.
    linked_group.add_developer(group_user)
    subgroup.add_developer(subgroup_user)
    project.add_developer(project_user)
    create(:group).add_developer(outside_user)
    create(:group_member, :invited, source: linked_group)
    create(:group_member, :access_request, source: linked_group)

    create(:organization_linked_group, organization: organization, group: linked_group)
  end

  def organization_user_ids
    Organizations::OrganizationUser.in_organization(organization).pluck(:user_id)
  end

  it 'adds the members of the group, its subgroups and its projects' do
    expect(execute).to be_success
    expect(organization_user_ids).to contain_exactly(owner.id, group_user.id, subgroup_user.id, project_user.id)
  end

  it 'gives the members default access' do
    execute

    expect(Organizations::OrganizationUser.in_organization(organization).where.not(user_id: owner.id))
      .to all(be_default)
  end

  it 'makes owners of the linked group owners of the organization' do
    execute

    expect(Organizations::OrganizationUser.find_by(organization: organization, user: owner)).to be_owner
  end

  it 'clears the cached owner list', :request_store do
    Organizations::OrganizationUser.owner_user_ids(organization)

    execute

    expect(Organizations::OrganizationUser.owner_user_ids(organization)).to include(owner.id)
  end

  it 'gives a bot owner of the linked group default access' do
    bot = create(:user, :project_bot)
    create(:group_member, :owner, source: linked_group, user: bot)

    execute

    expect(Organizations::OrganizationUser.find_by(organization: organization, user: bot)).to be_default
  end

  it 'gives an owner of a subgroup default access' do
    subgroup.add_owner(subgroup_user)

    execute

    expect(Organizations::OrganizationUser.find_by(organization: organization, user: subgroup_user)).to be_default
  end

  it 'grants the organization admin role to the owners' do
    allow(Authz::Organizations::OwnerRoleSync).to receive(:enabled?).and_return(true)

    expect(Authz::Organizations::GrantOwnerRoleWorker).to receive(:perform_async).with(organization.id)

    execute
  end

  it 'skips the role grant when the role sync is unavailable' do
    allow(Authz::Organizations::OwnerRoleSync).to receive(:enabled?).and_return(false)

    expect(Authz::Organizations::GrantOwnerRoleWorker).not_to receive(:perform_async)

    execute
  end

  it 'keeps the access level of an existing organization owner' do
    create(:organization_user, :owner, organization: organization, user: group_user)

    execute

    expect(Organizations::OrganizationUser.find_by(organization: organization, user: group_user)).to be_owner
  end

  it 'is safe to rerun' do
    execute

    expect { described_class.new(organization).execute }.not_to change { organization_user_ids.size }
  end

  context 'when the linked group has no owners' do
    let_it_be(:ownerless_organization) { create(:organization) }
    let_it_be(:ownerless_group) { create(:group, developers: group_user, organization: default_organization) }

    subject(:execute) { described_class.new(ownerless_organization).execute }

    before_all do
      create(:organization_linked_group, organization: ownerless_organization, group: ownerless_group)
    end

    it 'adds the members and skips the role grant' do
      allow(Authz::Organizations::OwnerRoleSync).to receive(:enabled?).and_return(true)

      expect(Authz::Organizations::GrantOwnerRoleWorker).not_to receive(:perform_async)

      expect(execute).to be_success
      expect(Organizations::OrganizationUser.in_organization(ownerless_organization).pluck(:user_id))
        .to contain_exactly(group_user.id)
    end
  end

  context 'when the organization has no linked group' do
    subject(:execute) { described_class.new(create(:organization)).execute }

    it 'returns an error' do
      expect(execute).to be_error
      expect(execute.message).to eq('Organization has no linked group')
    end
  end

  context 'when the organization flag is disabled' do
    before do
      stub_organization_release(org_linked_group: false)
    end

    it 'adds no users' do
      expect(execute).to be_error
      expect(organization_user_ids).to be_empty
    end
  end
end
