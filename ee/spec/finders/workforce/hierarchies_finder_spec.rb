# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::HierarchiesFinder, :saas, :request_store, feature_category: :value_stream_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:tenant) { create(:group_with_plan, plan: :ultimate_plan, organization: organization) }
  let_it_be(:other_tenant) { create(:group_with_plan, plan: :ultimate_plan, organization: organization) }
  let_it_be(:other_org_tenant) { create(:group_with_plan, plan: :ultimate_plan) }
  let_it_be(:hierarchy) { create(:workforce_hierarchy, group: tenant) }
  let_it_be(:other_hierarchy) { create(:workforce_hierarchy, group: other_tenant) }
  let_it_be(:other_org_hierarchy) { create(:workforce_hierarchy, group: other_org_tenant) }
  let_it_be(:user) { create(:user) }

  subject(:result) { described_class.new(user, organization: organization).execute }

  before_all do
    tenant.add_maintainer(user)
    other_tenant.add_developer(user)
    other_org_tenant.add_maintainer(user)
  end

  before do
    stub_feature_flags(workforce_unit_filter: true)
    stub_licensed_features(workforce_hierarchies: true)
    stub_saas_features(workforce_hierarchies: true)
  end

  it 'returns only hierarchies of the organization where the user can read, not a Developer membership' do
    expect(result).to contain_exactly(hierarchy)
  end

  it 'returns nothing when the flag is disabled' do
    stub_feature_flags(workforce_unit_filter: false)

    expect(result).to be_empty
  end

  it 'returns nothing for an anonymous user' do
    expect(described_class.new(nil, organization: organization).execute).to be_empty
  end

  it 'ignores a pending access request' do
    requester = create(:user)
    create(:group_member, :maintainer, :access_request, source: other_tenant, user: requester)

    expect(described_class.new(requester, organization: organization).execute).to be_empty
  end

  it 'ignores a Maintainer role on a subgroup of the tenant' do
    subgroup_user = create(:user)
    create(:group, parent: other_tenant).add_maintainer(subgroup_user)

    expect(described_class.new(subgroup_user, organization: organization).execute).to be_empty
  end

  it 'returns a hierarchy the user reaches as Maintainer through a group share' do
    shared_user = create(:user)
    team = create(:group, organization: organization, maintainers: shared_user)
    create(:group_group_link, shared_group: other_tenant, shared_with_group: team, group_access: Gitlab::Access::MAINTAINER)

    expect(described_class.new(shared_user, organization: organization).execute).to contain_exactly(other_hierarchy)
  end

  it 'ignores a Developer share, which the ability denies' do
    shared_user = create(:user)
    team = create(:group, organization: organization, maintainers: shared_user)
    create(:group_group_link, shared_group: other_tenant, shared_with_group: team, group_access: Gitlab::Access::DEVELOPER)

    expect(described_class.new(shared_user, organization: organization).execute).to be_empty
  end

  context 'with an admin who is not a member', :enable_admin_mode do
    let_it_be(:admin) { create(:admin) }

    it 'returns every hierarchy of the organization the admin can read' do
      expect(described_class.new(admin, organization: organization).execute)
        .to contain_exactly(hierarchy, other_hierarchy)
    end

    it 'matches the ability for each hierarchy' do
      listed = described_class.new(admin, organization: organization).execute

      expect(listed).to all(satisfy { |h| Ability.allowed?(admin, :read_workforce_hierarchy, h) })
    end

    it 'skips hierarchies of another organization, of an organization tenant and of a subgroup' do
      create(:workforce_hierarchy, :instance_level, organization: organization)
      subgroup = create(:group, parent: tenant)
      # Neither is valid on a subgroup, so both are saved without validation.
      integration = build(:workday_integration, group: subgroup).tap { |record| record.save!(validate: false) }
      build(:workforce_hierarchy, group: subgroup, integration: integration).save!(validate: false)

      expect(described_class.new(admin, organization: organization).execute)
        .to contain_exactly(hierarchy, other_hierarchy)
    end

    it 'does not add queries as top-level groups without a hierarchy are created' do
      control = ActiveRecord::QueryRecorder.new { described_class.new(admin, organization: organization).execute.to_a }

      3.times { create(:group_with_plan, plan: :ultimate_plan, organization: organization) }

      expect { described_class.new(admin, organization: organization).execute.to_a }.not_to exceed_query_limit(control)
    end
  end

  context 'with an organization owner who is not a group member' do
    it 'returns every hierarchy of the organization the owner can read' do
      owner = create(:organization_owner, organization: organization).user

      fresh_organization = Organizations::Organization.find(organization.id)

      expect(described_class.new(owner, organization: fresh_organization).execute)
        .to contain_exactly(hierarchy, other_hierarchy)
    end
  end

  context 'with an auditor' do
    it 'returns nothing, because auditors do not hold the permission' do
      expect(described_class.new(create(:auditor), organization: organization).execute).to be_empty
    end
  end

  context 'with an admin outside admin mode' do
    it 'returns nothing' do
      expect(described_class.new(create(:admin), organization: organization).execute).to be_empty
    end
  end

  it 'does not add queries per hierarchy' do
    control = ActiveRecord::QueryRecorder.new { described_class.new(user, organization: organization).execute.to_a }

    3.times do
      create(:group_with_plan, plan: :ultimate_plan, organization: organization).tap do |group|
        group.add_maintainer(user)
        create(:workforce_hierarchy, group: group)
      end
    end

    expect { described_class.new(user, organization: organization).execute.to_a }.not_to exceed_query_limit(control)
  end

  it 'returns nothing when the feature is not licensed' do
    stub_licensed_features(workforce_hierarchies: false)

    expect(result).to be_empty
  end
end
