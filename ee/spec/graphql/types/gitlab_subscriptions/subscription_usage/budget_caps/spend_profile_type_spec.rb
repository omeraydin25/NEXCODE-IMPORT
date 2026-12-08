# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileType,
  feature_category: :consumables_cost_management do
  specify { expect(described_class.graphql_name).to eq('GitlabSubscriptionSpendProfile') }

  specify { expect(described_class).to require_graphql_authorizations(:read_subscription_usage) }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(
      :id, :name, :shared_cap, :shared_cap_enabled, :is_default, :members_count, :shared_credits_used, :members
    )
  end

  it 'filters members by user global IDs' do
    expect(described_class.fields['members'].arguments['userIds'].type.to_type_signature).to eq('[UserID!]')
  end
end
