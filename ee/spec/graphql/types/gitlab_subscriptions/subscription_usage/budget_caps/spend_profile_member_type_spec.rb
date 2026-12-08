# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberType,
  feature_category: :consumables_cost_management do
  include GraphqlHelpers

  specify { expect(described_class.graphql_name).to eq('GitlabSubscriptionSpendProfileMember') }

  specify { expect(described_class).to require_graphql_authorizations(:read_subscription_usage) }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:user_id, :user)
  end

  describe 'fields' do
    let_it_be(:user) { create(:user) }

    let(:member) do
      GitlabSubscriptions::SubscriptionsUsage::BudgetCaps::SpendProfileMember.new(entity_id: user.id.to_s)
    end

    let(:member_type) { described_class.send(:new, member, {}) }

    it 'returns the user and its global ID' do
      expect(member_type.user_id.to_s).to eq(user.to_global_id.to_s)
      expect(batch_sync { member_type.user }).to eq(user)
    end

    context 'when the user no longer exists' do
      let(:member) do
        GitlabSubscriptions::SubscriptionsUsage::BudgetCaps::SpendProfileMember
        .new(entity_id: non_existing_record_id.to_s)
      end

      it 'returns the global ID without a user' do
        expect(member_type.user_id.model_id).to eq(non_existing_record_id.to_s)
        expect(batch_sync { member_type.user }).to be_nil
      end
    end
  end
end
