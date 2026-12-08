# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::GitlabSubscriptions::PreviewBillableUserChangeResolver, feature_category: :subscription_management do
  include GraphqlHelpers

  describe '#resolve' do
    let_it_be(:group) { create(:group) }
    let_it_be(:user) { create(:user, owner_of: group) }
    let_it_be(:other_user) { create(:user) }

    let(:request) { ActionDispatch::TestRequest.create }
    let(:args) { { add_user_ids: [other_user.id], role: 'DEVELOPER' } }
    let(:rate_limit_key) { described_class::RATE_LIMIT_KEY }
    let(:limit) { Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits.limit_for(rate_limit_key) }

    subject(:resolve_preview) do
      resolve(described_class, obj: group, args: args, ctx: { current_user: user, request: request })
    end

    before do
      stub_application_setting(preview_billable_user_change_limit: 60)
    end

    def exhaust_rate_limit(user)
      Gitlab::ApplicationRateLimiter.throttled?(rate_limit_key, scope: { user: user }, cost: limit)
    end

    context 'when the context has no request', :clean_gitlab_redis_rate_limiting do
      let(:request) { nil }

      it 'still counts against the limit, without logging the request', :aggregate_failures do
        exhaust_rate_limit(user)
        expect(Gitlab::AuthLogger).not_to receive(:error)

        expect_graphql_error_to_be_created(
          Gitlab::Graphql::Errors::RateLimitedError,
          Gitlab::ApplicationRateLimiter.throttled_error_message
        ) { resolve_preview }
      end
    end

    context 'when enforcement is disabled', :clean_gitlab_redis_rate_limiting, :request_store do
      before do
        stub_feature_flags(preview_billable_user_change_rate_limit: false)
      end

      it 'logs requests over the limit without blocking them' do
        exhaust_rate_limit(user)

        expect { resolve_preview }.not_to raise_error
        expect(Gitlab::Instrumentation::RateLimitState.payload[:rate_limit_state]).to include(
          'applimiter_gitlab_subscriptions_preview_billable_user_change:' \
            'limit_subscriptions_preview_billable_user_change_by_user_log:log'
        )
      end
    end
  end
end
