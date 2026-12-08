# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::PolicyOptIn, feature_category: :security_policy_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }

  # A fresh record per example: the organization caches its settings.
  let(:organization) { ::Organizations::Organization.find(group.organization_id) }

  include_context 'with the policy store experiment active'

  def policy(namespace: nil)
    traits = namespace ? [] : [:without_namespace]

    create(:govern_policy, *traits, namespace: namespace, organization: organization)
  end

  # @note Fresh records per check: both cache the settings they have read.
  def active?(policy, group = nil)
    described_class.new(::Organizations::Organization.find(organization.id))
      .active?(policy, group && ::Group.find(group.id))
  end

  it 'follows the organization for an organization-wide policy', :aggregate_failures do
    expect(active?(policy)).to be(false)

    opt_organization_into_policy_store!(organization)

    expect(active?(policy)).to be(true)
  end

  it 'follows the top-level group for a group policy, whatever the organization chose', :aggregate_failures do
    opt_organization_into_policy_store!(organization)
    subgroup_policy = policy(namespace: subgroup)

    expect(active?(subgroup_policy, subgroup)).to be(false)

    opt_root_group_into_policy_store!(group)

    expect(active?(subgroup_policy, subgroup)).to be(true)
  end

  it 'is off for a policy whose namespace is not a group' do
    opt_organization_into_policy_store!(organization)

    expect(active?(policy(namespace: create(:user_namespace, organization: organization)))).to be(false)
  end
end
