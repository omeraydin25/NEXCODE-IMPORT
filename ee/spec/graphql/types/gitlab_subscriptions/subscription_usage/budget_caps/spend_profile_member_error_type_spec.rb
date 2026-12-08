# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberErrorType,
  feature_category: :consumables_cost_management do
  specify { expect(described_class.graphql_name).to eq('GitlabSubscriptionSpendProfileMemberError') }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:user_id, :user, :reason, :message, :current_spend_profile)
  end
end
