# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::GitlabSubscriptions::User::CreditsUsageResolver, :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, guests: user) }

  before do
    stub_licensed_features(group_usage_billing: true)
    allow(Gitlab::SubscriptionPortal::SubscriptionUsageClient).to receive(:new).and_call_original
  end

  def resolve_credits_usage(current_user: user, namespace_path: group.full_path)
    resolve(
      described_class,
      obj: current_user,
      args: { namespace_path: namespace_path },
      ctx: { current_user: current_user }
    )
  end

  describe '#resolve' do
    it 'returns the credits usage of the current user in the namespace' do
      result = resolve_credits_usage

      expect(result).to be_a(GitlabSubscriptions::SubscriptionsUsage::User::CreditsUsage)
      expect(result.namespace).to eq(group)
    end

    it_behaves_like 'subscription usage rate limited resolver' do
      let(:rate_limit_keys) { %i[credits_usage_per_minute credits_usage_per_hour credits_usage_per_day] }
      let(:enforce_flag) { :enforce_credits_usage_rate_limits }
      let(:rate_limit_log_message) { 'Credits usage rate limit exceeded' }
      let(:rate_limit_user) { user }
      let(:rate_limit_namespace) { group }
      let(:expected_result_class) { GitlabSubscriptions::SubscriptionsUsage::User::CreditsUsage }

      def resolve_rate_limited
        resolve_credits_usage
      end

      def resolve_unauthorized
        resolve_credits_usage(current_user: create(:user))
      end
    end
  end
end
