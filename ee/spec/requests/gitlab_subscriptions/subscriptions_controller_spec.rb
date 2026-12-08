# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::SubscriptionsController, :clean_gitlab_redis_sessions,
  :clean_gitlab_redis_rate_limiting, feature_category: :subscription_management do
  include SessionHelpers

  shared_examples 'requires authentication' do
    it 'requires authentication' do
      request
      expect(response).to redirect_to(new_user_session_path)
    end

    it 'does not check the rate limit' do
      stub_saas_features(gitlab_com_subscriptions: true)
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

      request

      expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?)
    end
  end

  shared_context 'with a payment form rate limit' do |rate_limit_key:, client_method:|
    before do
      stub_saas_features(gitlab_com_subscriptions: true)
      stub_application_setting("#{rate_limit_key}_per_hour_limit": 1)
      allow(Gitlab::SubscriptionPortal::Client).to receive(client_method).and_return({ data: {} })
      allow(Gitlab::AuthLogger).to receive(:error).and_call_original
    end

    def expect_rate_limit_auth_log(rate_limit_key)
      expect(Gitlab::AuthLogger).to have_received(:error).with(
        hash_including(message: 'Application_Rate_Limiter_Request', env: :"#{rate_limit_key}_request_limit")
      )
    end

    def expect_no_rate_limit_auth_log
      expect(Gitlab::AuthLogger).not_to have_received(:error)
        .with(hash_including(message: 'Application_Rate_Limiter_Request'))
    end
  end

  shared_examples 'payment form rate limit' do |rate_limit_key:, client_method:|
    include_context 'with a payment form rate limit', rate_limit_key: rate_limit_key, client_method: client_method

    let(:rate_limited_message) { "You've reached the maximum amount of tries. Wait about 1 hour and try again." }

    it 'checks the rate limit with the expected scope' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

      request

      expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
        .with(rate_limit_key, scope: rate_limit_scope)
    end

    it 'logs the identity verification user ID on the request log line' do
      metadata = nil
      callback = ->(event) { metadata = event.payload[:metadata] }

      ActiveSupport::Notifications.subscribed(callback, 'process_action.action_controller') { request }

      expect(metadata['meta.identity_verification_user_id']).to eq(identity_verification_user_id)
    end

    context 'when the request is over the limit and the enforce flag is enabled' do
      it 'responds with too many requests' do
        2.times { make_request }

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(json_response['message']).to eq(rate_limited_message)
        expect(Gitlab::SubscriptionPortal::Client).to have_received(client_method).once
        expect_rate_limit_auth_log(rate_limit_key)
      end
    end
  end

  shared_examples 'payment form rate limit settings' do |rate_limit_key:, client_method:|
    include_context 'with a payment form rate limit', rate_limit_key: rate_limit_key, client_method: client_method

    context 'when the request is under the limit' do
      it 'calls the subscription portal' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::SubscriptionPortal::Client).to have_received(client_method).once
        expect_no_rate_limit_auth_log
      end
    end

    context 'when the request is over the limit and the enforce flag is disabled' do
      before do
        stub_feature_flags(enforce_subscriptions_payment_form_rate_limits: false)
      end

      it 'calls the subscription portal' do
        2.times { make_request }

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::SubscriptionPortal::Client).to have_received(client_method).twice
        expect_no_rate_limit_auth_log
      end
    end

    context 'when the request has the rate limit bypass header' do
      before do
        allow(Gitlab::Throttle).to receive(:bypass_header).and_return('HTTP_X_GITLAB_BYPASS_RATE_LIMIT')
      end

      it 'does not limit the request' do
        2.times { make_request(headers: { 'X-Gitlab-Bypass-Rate-Limit' => '1' }) }

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::SubscriptionPortal::Client).to have_received(client_method).twice
        expect_no_rate_limit_auth_log
      end
    end

    context 'when GitLab.com subscriptions are not available' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_return(true)
      end

      it 'does not check the rate limit' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::SubscriptionPortal::Client).to have_received(client_method).once
        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?)
      end
    end

    context 'when the limit is set to 0' do
      before do
        stub_application_setting("#{rate_limit_key}_per_hour_limit": 0)
      end

      it 'does not limit the request' do
        2.times { make_request }

        expect(response).to have_gitlab_http_status(:ok)
        expect(Gitlab::SubscriptionPortal::Client).to have_received(client_method).twice
        expect_no_rate_limit_auth_log
      end
    end
  end

  shared_examples 'payment form rate limit for signed in and identity verification users' do |rate_limit_key:,
    client_method:|
    context 'when the user is signed in' do
      let_it_be(:current_user) { create(:user) }
      let(:rate_limit_scope) { { user: current_user } }
      let(:identity_verification_user_id) { nil }

      before do
        sign_in(current_user)
      end

      it_behaves_like 'payment form rate limit', rate_limit_key: rate_limit_key, client_method: client_method
      it_behaves_like 'payment form rate limit settings', rate_limit_key: rate_limit_key, client_method: client_method
    end

    context 'when the user is undergoing identity verification' do
      let_it_be(:unverified_user) { create(:user) }
      let(:rate_limit_scope) { { ip: '127.0.0.1' } }
      let(:identity_verification_user_id) { unverified_user.id }

      before do
        stub_session(session_data: { verification_user_id: unverified_user.id })
      end

      it_behaves_like 'payment form rate limit', rate_limit_key: rate_limit_key, client_method: client_method
    end

    context 'when a signed-in user has an identity verification session for another user' do
      let_it_be(:current_user) { create(:user) }
      let_it_be(:unverified_user) { create(:user) }
      let(:rate_limit_scope) { { ip: '127.0.0.1' } }
      let(:identity_verification_user_id) { unverified_user.id }

      before do
        stub_session(session_data: { verification_user_id: unverified_user.id })
        sign_in(current_user)
      end

      it_behaves_like 'payment form rate limit', rate_limit_key: rate_limit_key, client_method: client_method
    end
  end

  describe 'GET /payment_form' do
    subject(:request) { make_request }

    def make_request(headers: {})
      get payment_form_subscriptions_path(id: 'payment-form-id'), headers: headers
    end

    it_behaves_like 'requires authentication'

    context 'when user is undergoing identity verification' do
      let_it_be(:unverified_user) { create(:user) }

      before do
        stub_session(session_data: { verification_user_id: unverified_user.id })
      end

      it 'skips authentication' do
        expect(Gitlab::SubscriptionPortal::Client)
          .to receive(:payment_form_params)
          .with('payment-form-id', nil, '127.0.0.1')
          .and_return({ data: {} })

        request
        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'when user has verified a credit card' do
        let!(:credit_card) { create(:credit_card_validation, user: unverified_user) }

        it_behaves_like 'requires authentication'
      end
    end

    it_behaves_like 'payment form rate limit for signed in and identity verification users',
      rate_limit_key: :subscriptions_payment_form, client_method: :payment_form_params
  end

  describe 'POST /validate_payment_method' do
    subject(:request) { make_request }

    def make_request(headers: {})
      post validate_payment_method_subscriptions_path(id: 'payment-method-id'), headers: headers
    end

    it_behaves_like 'requires authentication'

    context 'when user is undergoing identity verification' do
      let_it_be(:unverified_user) { create(:user) }

      before do
        stub_session(session_data: { verification_user_id: unverified_user.id })
      end

      it 'validates the payment method with the unverified user ID' do
        expect(Gitlab::SubscriptionPortal::Client)
          .to receive(:validate_payment_method)
          .with('payment-method-id', { gitlab_user_id: unverified_user.id })
          .and_return({})

        request
        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'when user has verified a credit card' do
        let!(:credit_card) { create(:credit_card_validation, user: unverified_user) }

        it_behaves_like 'requires authentication'
      end
    end

    context 'when the user is authenticated' do
      it 'validates the payment method with the authenticated user ID' do
        current_user = create(:user)

        sign_in(current_user)

        expect(Gitlab::SubscriptionPortal::Client)
          .to receive(:validate_payment_method)
          .with('payment-method-id', { gitlab_user_id: current_user.id })
          .and_return({})

        request
        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    it_behaves_like 'payment form rate limit for signed in and identity verification users',
      rate_limit_key: :subscriptions_validate_payment_method, client_method: :validate_payment_method
  end
end
