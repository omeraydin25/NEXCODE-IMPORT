# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::SubscriptionsUsage::BudgetCaps, feature_category: :consumables_cost_management do
  let_it_be(:user1) { create(:user) }
  let_it_be(:user2) { create(:user) }

  let(:subscription_usage) { instance_double(GitlabSubscriptions::SubscriptionUsage) }
  let(:subscription_usage_client) { instance_double(Gitlab::SubscriptionPortal::SubscriptionUsageClient) }

  subject(:budget_caps) { described_class.new(subscription_usage: subscription_usage) }

  before do
    allow(subscription_usage).to receive(:subscription_usage_client).and_return(subscription_usage_client)
  end

  describe '#subscription_cap' do
    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(client_response)
    end

    context 'when the client returns a successful response' do
      let(:client_response) do
        { success: true, budgetControls: { subscription: { subscriptionCap: 500.0 } } }
      end

      it 'returns the subscription cap' do
        expect(budget_caps.subscription_cap).to eq(500.0)
      end
    end

    context 'when the client returns an unsuccessful response' do
      let(:client_response) { { success: false } }

      it 'returns nil' do
        expect(budget_caps.subscription_cap).to be_nil
      end
    end

    context 'when the response is missing subscription data' do
      let(:client_response) { { success: true, budgetControls: {} } }

      it 'returns nil' do
        expect(budget_caps.subscription_cap).to be_nil
      end
    end
  end

  describe '#subscription_cap_enabled' do
    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(client_response)
    end

    context 'when the client returns a successful response' do
      let(:client_response) do
        { success: true, budgetControls: { subscription: { subscriptionCapEnabled: true } } }
      end

      it 'returns the enabled status' do
        expect(budget_caps.subscription_cap_enabled).to be(true)
      end
    end

    context 'when the client returns an unsuccessful response' do
      let(:client_response) { { success: false } }

      it 'returns nil' do
        expect(budget_caps.subscription_cap_enabled).to be_nil
      end
    end
  end

  describe '#flat_user_cap' do
    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(client_response)
    end

    context 'when the client returns a successful response' do
      let(:client_response) do
        { success: true, budgetControls: { subscription: { flatUserCap: 100.0 } } }
      end

      it 'returns the flat user cap' do
        expect(budget_caps.flat_user_cap).to eq(100.0)
      end
    end

    context 'when the client returns an unsuccessful response' do
      let(:client_response) { { success: false } }

      it 'returns nil' do
        expect(budget_caps.flat_user_cap).to be_nil
      end
    end
  end

  describe '#flat_user_cap_enabled' do
    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(client_response)
    end

    context 'when the client returns a successful response' do
      let(:client_response) do
        { success: true, budgetControls: { subscription: { flatUserCapEnabled: false } } }
      end

      it 'returns the enabled status' do
        expect(budget_caps.flat_user_cap_enabled).to be(false)
      end
    end
  end

  describe '#daily_cap and #daily_cap_enabled' do
    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(
        { success: true, budgetControls: { subscription: { dailyCap: 5.0, dailyCapEnabled: true } } }
      )
    end

    it 'returns the daily cap fields' do
      expect(budget_caps.daily_cap).to eq(5.0)
      expect(budget_caps.daily_cap_enabled).to be(true)
    end
  end

  describe '#user_overrides' do
    let(:overrides_response) do
      {
        success: true,
        budgetControls: {
          userBudgetCapOverrides: {
            nodes: [
              {
                entityId: user1.id.to_s,
                cap: 150.0,
                capEnabled: true,
                dailyCap: 5.0,
                dailyCapEnabled: true,
                createdAt: '2026-04-01T12:00:00Z',
                updatedAt: '2026-04-01T12:00:00Z'
              },
              {
                entityId: user2.id.to_s,
                cap: 200.0,
                capEnabled: false,
                createdAt: '2026-04-02T08:00:00Z',
                updatedAt: '2026-04-02T08:00:00Z'
              }
            ],
            pageInfo: {
              hasNextPage: true,
              hasPreviousPage: false,
              startCursor: 'start_cursor',
              endCursor: 'end_cursor'
            }
          }
        }
      }
    end

    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(overrides_response)
    end

    it 'returns an ExternallyPaginatedArray' do
      result = budget_caps.user_overrides

      expect(result).to be_a(Gitlab::Graphql::ExternallyPaginatedArray)
    end

    it 'includes override nodes with correct data' do
      result = budget_caps.user_overrides

      expect(result.size).to eq(2)
      expect(result.first.entity_id).to eq(user1.id.to_s)
      expect(result.first.cap).to eq(150.0)
      expect(result.last.entity_id).to eq(user2.id.to_s)
      expect(result.last.cap).to eq(200.0)
    end

    it 'includes the daily cap fields' do
      result = budget_caps.user_overrides

      expect(result.first).to have_attributes(daily_cap: 5.0, daily_cap_enabled: true)
      expect(result.last).to have_attributes(daily_cap: nil, daily_cap_enabled: nil)
    end

    it 'sets declarative_policy_subject on each override' do
      result = budget_caps.user_overrides

      result.each do |override|
        expect(override.declarative_policy_subject).to eq(subscription_usage)
      end
    end

    it 'preserves pagination info' do
      result = budget_caps.user_overrides

      expect(result.start_cursor).to eq('start_cursor')
      expect(result.end_cursor).to eq('end_cursor')
    end

    context 'with user_ids filter' do
      let(:user_gid) { ::Types::GlobalIDType[::User].coerce_isolated_input("gid://gitlab/User/#{user1.id}") }

      it 'converts GlobalIDs to entity_id strings' do
        expect(subscription_usage_client).to receive(:get_budget_caps)
          .with(entity_ids: [user1.id.to_s], args: {})
          .and_return(overrides_response)

        budget_caps.user_overrides(user_ids: [user_gid])
      end
    end

    context 'with pagination arguments' do
      it 'forwards first and after arguments' do
        expect(subscription_usage_client).to receive(:get_budget_caps)
          .with(entity_ids: nil, args: { first: 10, after: 'cursor123' })
          .and_return(overrides_response)

        budget_caps.user_overrides(first: 10, after: 'cursor123')
      end

      it 'caps first and last at the CustomersDot page size, which bounds the query cost' do
        expect(subscription_usage_client).to receive(:get_budget_caps)
          .with(entity_ids: nil, args: { first: 20 }).ordered.and_return(overrides_response)
        expect(subscription_usage_client).to receive(:get_budget_caps)
          .with(entity_ids: nil, args: { last: 20, before: 'cursor123' }).ordered.and_return(overrides_response)

        budget_caps.user_overrides(first: 100)
        budget_caps.user_overrides(last: 25, before: 'cursor123')
      end
    end

    context 'when the client returns an unsuccessful response' do
      let(:overrides_response) { { success: false } }

      it 'tracks the error and returns an empty page' do
        expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception).with(
          an_instance_of(StandardError),
          response: overrides_response
        )

        result = budget_caps.user_overrides

        expect(result).to be_a(Gitlab::Graphql::ExternallyPaginatedArray)
        expect(result).to be_empty
      end
    end

    context 'when overrides data is missing' do
      let(:overrides_response) { { success: true, budgetControls: {} } }

      it 'returns an empty page' do
        result = budget_caps.user_overrides

        expect(result).to be_a(Gitlab::Graphql::ExternallyPaginatedArray)
        expect(result).to be_empty
      end
    end

    context 'when nodes are empty' do
      let(:overrides_response) do
        { success: true, budgetControls: { userBudgetCapOverrides: { nodes: [] } } }
      end

      it 'returns an empty page' do
        result = budget_caps.user_overrides

        expect(result).to be_a(Gitlab::Graphql::ExternallyPaginatedArray)
        expect(result).to be_empty
      end
    end
  end

  describe '#spend_profiles' do
    let(:nodes) do
      [
        { id: '1', isDefault: true, name: 'Everyone', sharedCap: nil, sharedCapEnabled: false,
          membersCount: nil, sharedCreditsUsed: 12.5 },
        { id: '7', isDefault: false, name: 'Team A', sharedCap: 500.0, sharedCapEnabled: true,
          membersCount: 3, sharedCreditsUsed: 0.0 }
      ]
    end

    before do
      allow(subscription_usage_client).to receive(:get_spend_profiles)
        .and_return({ success: true, spendProfiles: nodes })
    end

    it 'returns the spend profiles in the CustomersDot order' do
      expect(budget_caps.spend_profiles).to contain_exactly(
        have_attributes(id: '1', name: 'Everyone', shared_cap: nil, shared_cap_enabled: false, is_default: true,
          members_count: nil, shared_credits_used: 12.5, declarative_policy_subject: subscription_usage),
        have_attributes(id: '7', name: 'Team A', shared_cap: 500.0, shared_cap_enabled: true, is_default: false,
          members_count: 3, shared_credits_used: 0.0)
      )
      expect(budget_caps.spend_profiles.map(&:id)).to eq(%w[1 7])
    end

    context 'when CustomersDot budget controls are off' do
      let(:nodes) { nil }

      it 'returns nil' do
        expect(budget_caps.spend_profiles).to be_nil
      end
    end
  end

  describe '#spend_profile' do
    let(:node) do
      { id: '7', isDefault: false, name: 'Team A', sharedCap: 500.0, sharedCapEnabled: true,
        membersCount: 3, sharedCreditsUsed: 0.0 }
    end

    before do
      allow(subscription_usage_client).to receive(:get_spend_profile).and_return({ success: true, spendProfile: node })
    end

    it 'fetches the spend profile with the ID' do
      expect(budget_caps.spend_profile('7')).to have_attributes(
        id: '7', name: 'Team A', members_count: 3, declarative_policy_subject: subscription_usage
      )
      expect(subscription_usage_client).to have_received(:get_spend_profile).with(id: '7', members_request: nil)
    end

    context 'with the members arguments' do
      it 'fetches the members in the same request' do
        budget_caps.spend_profile('7', members: { first: 50, user_ids: [user1.to_global_id] })

        expect(subscription_usage_client).to have_received(:get_spend_profile)
          .with(id: '7', members_request: { entity_ids: [user1.id.to_s], args: { first: 20 } })
      end
    end

    context 'when no spend profile has the ID' do
      let(:node) { nil }

      it 'returns nil' do
        expect(budget_caps.spend_profile('999')).to be_nil
      end
    end
  end

  describe '#spend_profile_members' do
    let(:policy_subject) { subscription_usage }
    let(:spend_profile) do
      described_class::SpendProfile.new(
        id: '7', is_default: false, budget_caps: budget_caps, declarative_policy_subject: policy_subject
      )
    end

    let(:members) do
      {
        nodes: [{ entityId: user1.id.to_s }, { entityId: user2.id.to_s }],
        pageInfo: { hasNextPage: true, hasPreviousPage: false, startCursor: 'a', endCursor: 'b' }
      }
    end

    let(:node) { { id: '7', members: members } }

    before do
      allow(subscription_usage_client).to receive(:get_spend_profile).and_return({ success: true, spendProfile: node })
    end

    it 'returns a page of members' do
      result = budget_caps.spend_profile_members(spend_profile)

      expect(subscription_usage_client).to have_received(:get_spend_profile)
        .with(id: '7', members_request: { entity_ids: nil, args: {} })
      expect(result).to be_a(Gitlab::Graphql::ExternallyPaginatedArray)
      expect(result).to contain_exactly(
        have_attributes(entity_id: user1.id.to_s, declarative_policy_subject: subscription_usage),
        have_attributes(entity_id: user2.id.to_s, declarative_policy_subject: subscription_usage)
      )
      expect(result).to have_attributes(
        start_cursor: 'a', end_cursor: 'b', has_next_page: true, has_previous_page: false
      )
    end

    it 'asks for the same members as `spend_profile`, so the client returns its cached response' do
      budget_caps.spend_profile('7', members: { first: 50 })
      budget_caps.spend_profile_members(spend_profile, first: 50)

      expect(subscription_usage_client).to have_received(:get_spend_profile)
        .with(id: '7', members_request: { entity_ids: nil, args: { first: 20 } }).twice
    end

    it 'filters by user IDs and passes the pagination arguments' do
      budget_caps.spend_profile_members(spend_profile, user_ids: [user1.to_global_id], first: 5, after: 'a')

      expect(subscription_usage_client).to have_received(:get_spend_profile)
        .with(id: '7', members_request: { entity_ids: [user1.id.to_s], args: { first: 5, after: 'a' } })
    end

    it 'clamps the page size to the CustomersDot maximum' do
      budget_caps.spend_profile_members(spend_profile, first: 100)
      budget_caps.spend_profile_members(spend_profile, last: 50, before: 'b')

      expect(subscription_usage_client).to have_received(:get_spend_profile)
        .with(id: '7', members_request: { entity_ids: nil, args: { first: 20 } })
      expect(subscription_usage_client).to have_received(:get_spend_profile)
        .with(id: '7', members_request: { entity_ids: nil, args: { last: 20, before: 'b' } })
    end

    it 'does not filter for an empty list of user IDs' do
      budget_caps.spend_profile_members(spend_profile, user_ids: [])

      expect(subscription_usage_client).to have_received(:get_spend_profile)
        .with(id: '7', members_request: { entity_ids: nil, args: {} })
    end

    context 'with an organization as the policy subject' do
      let(:policy_subject) { build_stubbed(:organization) }

      it 'gives the members the policy subject of the spend profile' do
        expect(budget_caps.spend_profile_members(spend_profile).map(&:declarative_policy_subject))
          .to all(eq(policy_subject))
      end
    end

    context 'with the default spend profile' do
      let(:spend_profile) do
        described_class::SpendProfile.new(
          id: '1', is_default: true, budget_caps: budget_caps, declarative_policy_subject: policy_subject
        )
      end

      it 'returns an empty page without calling CustomersDot' do
        expect(budget_caps.spend_profile_members(spend_profile)).to be_empty
        expect(subscription_usage_client).not_to have_received(:get_spend_profile)
      end
    end

    context 'when no spend profile has the ID' do
      let(:node) { nil }

      it 'returns an empty page' do
        expect(budget_caps.spend_profile_members(spend_profile)).to be_empty
      end
    end

    context 'when CustomersDot returns no members connection' do
      let(:members) { nil }

      it 'returns an empty page' do
        expect(budget_caps.spend_profile_members(spend_profile)).to be_empty
      end
    end

    context 'when the spend profile has no members' do
      let(:members) { { nodes: [], pageInfo: { hasNextPage: false, hasPreviousPage: true, endCursor: 'b' } } }

      it 'returns an empty page with the CustomersDot cursors' do
        expect(budget_caps.spend_profile_members(spend_profile)).to be_empty
          .and have_attributes(end_cursor: 'b', has_previous_page: true)
      end
    end
  end

  describe described_class::SpendProfile do
    let(:owner) { instance_double(GitlabSubscriptions::SubscriptionsUsage::BudgetCaps) }

    describe '.from_cdot' do
      it 'maps the CustomersDot fields' do
        node = { id: '7', name: 'Team A', sharedCap: 500.0, sharedCapEnabled: true, isDefault: false,
                 membersCount: 3, sharedCreditsUsed: 1.5 }

        expect(described_class.from_cdot(node, budget_caps: owner,
          declarative_policy_subject: subscription_usage))
          .to have_attributes(
            id: '7', name: 'Team A', shared_cap: 500.0, shared_cap_enabled: true, is_default: false,
            members_count: 3, shared_credits_used: 1.5, budget_caps: owner,
            declarative_policy_subject: subscription_usage
          )
      end
    end

    describe '#fetch_members' do
      it 'asks BudgetCaps for the members of the spend profile' do
        spend_profile = described_class.new(id: '7', budget_caps: owner)
        page = Gitlab::Graphql::ExternallyPaginatedArray.new(nil, nil)
        allow(owner).to receive(:spend_profile_members).and_return(page)

        expect(spend_profile.fetch_members(first: 5)).to eq(page)
        expect(owner).to have_received(:spend_profile_members).with(spend_profile, first: 5)
      end
    end
  end

  describe '#namespace' do
    it 'delegates to subscription_usage' do
      namespace = build_stubbed(:group)
      allow(subscription_usage).to receive(:namespace).and_return(namespace)

      expect(budget_caps.namespace).to eq(namespace)
    end
  end

  describe '#declarative_policy_subject' do
    it 'delegates to subscription_usage' do
      expect(budget_caps.declarative_policy_subject).to eq(subscription_usage)
    end
  end

  describe 'strong memoization' do
    let(:client_response) do
      { success: true, budgetControls: { subscription: { subscriptionCap: 500.0 } } }
    end

    before do
      allow(subscription_usage_client).to receive(:get_budget_caps).and_return(client_response)
    end

    it 'memoizes subscription_data across multiple field accesses' do
      budget_caps.subscription_cap
      budget_caps.subscription_cap_enabled

      expect(subscription_usage_client).to have_received(:get_budget_caps).once
    end
  end
end
