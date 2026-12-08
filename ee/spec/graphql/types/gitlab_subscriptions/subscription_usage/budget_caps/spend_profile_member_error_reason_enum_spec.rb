# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberErrorReasonEnum,
  feature_category: :consumables_cost_management do
  specify { expect(described_class.graphql_name).to eq('GitlabSubscriptionSpendProfileMemberErrorReason') }

  it 'mirrors the CustomersDot reasons, plus OTHER' do
    expect(described_class.values.keys).to contain_exactly('IN_OTHER_SPEND_PROFILE', 'INVALID_ENTITY_ID', 'OTHER')
  end
end
