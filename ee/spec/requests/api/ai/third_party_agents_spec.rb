# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Ai::ThirdPartyAgents, :with_current_organization, feature_category: :ai_catalog_curation do
  using RSpec::Parameterized::TableSyntax

  include WorkhorseHelpers

  let_it_be(:authorized_user) { create(:user) }
  let_it_be_with_reload(:unauthorized_user) { build(:user) }
  let_it_be(:api_token) { create(:personal_access_token, scopes: %w[api], user: authorized_user) }
  let_it_be(:ai_features_token) { create(:personal_access_token, scopes: %w[ai_features], user: authorized_user) }
  let_it_be_with_reload(:unauthorized_token) do
    create(:personal_access_token, scopes: %w[api], user: unauthorized_user)
  end

  let_it_be(:current_user) { nil }
  let_it_be(:expires_at) { 1.hour.from_now.to_i }

  let(:headers) { {} }
  let(:token) { 'generated-jwt' }
  let(:service_response) do
    ServiceResponse.success(
      message: "Direct Access Token Generated",
      payload: {
        headers: {
          'x-gitlab-unit-primitive' => 'duo_agent_platform',
          'x-gitlab-authentication-type' => 'oidc'
        },
        token: token,
        expires_at: expires_at
      }
    )
  end

  before do
    stub_application_setting(disabled_direct_code_suggestions: false)
    stub_request(:post, %r{https://cloud.gitlab.com/auth/v1/code/user_access_token})
      .to_return(status: 200, body: { token: 'test-token', expires_at: expires_at }.to_json)
  end

  describe 'POST /ai/third_party_agents/direct_access' do
    subject(:post_api) do
      post api('/ai/third_party_agents/direct_access', current_user), headers: headers
    end

    context 'when user is not logged in' do
      let_it_be(:current_user) { nil }

      it 'returns 401 unauthorized' do
        post_api
        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'does not check the rate limit' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)

        post_api

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when a user who cannot create a direct access token is over the rate limit',
      :clean_gitlab_redis_rate_limiting do
      let_it_be(:current_user) { create(:user) }

      before do
        stub_application_setting(third_party_agents_direct_access_limit: 1)
      end

      it 'returns 429 instead of 403', :aggregate_failures do
        post api('/ai/third_party_agents/direct_access', current_user)

        expect(response).to have_gitlab_http_status(:forbidden)

        post api('/ai/third_party_agents/direct_access', current_user)

        expect(response).to have_gitlab_http_status(:too_many_requests)
      end
    end

    context 'when user is logged in' do
      let_it_be(:current_user) { authorized_user }

      let(:governing_namespace) { nil }

      before do
        allow_next_found_instance_of(User) do |user|
          allow(user).to receive(:allowed_to_use?).with(
            :duo_agent_platform, unit_primitive_name: :ai_gateway_model_provider_proxy
          ).and_return(true)
        end

        allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
          allow(authorizer).to receive(:governing_namespace).and_return(governing_namespace)
        end
      end

      context 'when token service succeeds' do
        before do
          allow_next_instance_of(Ai::ThirdPartyAgents::TokenService) do |service|
            allow(service).to receive(:direct_access_token).and_return(service_response)
          end
        end

        it 'returns the token response' do
          post_api

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response).to eq(service_response.payload.deep_stringify_keys)
        end

        context 'when the user cannot create a direct access token' do
          before do
            allow(Ability).to receive(:allowed?).and_call_original
            allow(Ability).to receive(:allowed?)
              .with(current_user, :create_third_party_agent_direct_access_token).and_return(false)
          end

          it 'returns 403 forbidden' do
            post_api

            expect(response).to have_gitlab_http_status(:forbidden)
          end
        end

        it_behaves_like 'an endpoint with the AI users per IP limit' do
          let(:user) { authorized_user }
        end

        it_behaves_like 'rate limited endpoint',
          rate_limit_key: :third_party_agents_direct_access, use_second_scope: false do
          def request
            post api('/ai/third_party_agents/direct_access', current_user)
          end
        end

        context 'when the user reaches the rate limit', :clean_gitlab_redis_rate_limiting do
          let_it_be(:other_user) { create(:user) }

          before do
            stub_application_setting(third_party_agents_direct_access_limit: 1)
          end

          it 'returns 429 for that user only', :aggregate_failures do
            post api('/ai/third_party_agents/direct_access', current_user)

            expect(response).to have_gitlab_http_status(:created)

            post api('/ai/third_party_agents/direct_access', current_user)

            expect(response).to have_gitlab_http_status(:too_many_requests)
            expect(response.headers['RateLimit-Name']).to eq('third_party_agents_direct_access')

            post api('/ai/third_party_agents/direct_access', other_user)

            expect(response).to have_gitlab_http_status(:created)
          end

          context 'when the third_party_agents_direct_access_rate_limit feature flag is disabled' do
            before do
              stub_feature_flags(third_party_agents_direct_access_rate_limit: false)
            end

            it 'logs but does not block the request over the limit', :aggregate_failures do
              rate_limit_state = []
              allow(Gitlab::Instrumentation::RateLimitState).to receive(:track).and_wrap_original do |original, *args|
                original.call(*args)
                rate_limit_state = Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, [])
              end

              post api('/ai/third_party_agents/direct_access', current_user)

              expect(response).to have_gitlab_http_status(:created)

              post api('/ai/third_party_agents/direct_access', current_user)

              expect(response).to have_gitlab_http_status(:created)
              expect(rate_limit_state).to include(
                'applimiter_third_party_agents_direct_access:limit_third_party_agents_direct_access_by_user_log:log'
              )
            end
          end
        end

        it_behaves_like 'authorizing granular token permissions',
          :create_third_party_agent_direct_access_token do
          let(:boundary_object) { :user }
          let(:user) { authorized_user }
          let(:request) { post api('/ai/third_party_agents/direct_access', personal_access_token: pat) }
        end
      end

      context 'when token service fails' do
        before do
          allow_next_instance_of(Ai::ThirdPartyAgents::TokenService) do |service|
            allow(service).to receive(:direct_access_token).and_return(
              ServiceResponse.error(message: 'Token creation failed')
            )
          end
        end

        it 'returns service unavailable' do
          post_api

          expect(response).to have_gitlab_http_status(:service_unavailable)
          expect(json_response).to eq({ 'message' => 'Token creation failed' })
        end
      end

      context 'when token service fails for a user-caused reason' do
        where(:reason, :status) do
          :missing_duo_namespace | :unprocessable_entity
          :duo_features_disabled | :forbidden
          :insufficient_credits  | :payment_required
        end

        with_them do
          before do
            allow_next_instance_of(Ai::ThirdPartyAgents::TokenService) do |service|
              allow(service).to receive(:direct_access_token).and_return(
                ServiceResponse.error(message: 'Token creation failed', reason: reason)
              )
            end
          end

          it 'returns a client error' do
            post_api

            expect(response).to have_gitlab_http_status(status)
            expect(json_response).to eq({ 'message' => 'Token creation failed' })
          end
        end
      end

      context 'when the governing namespace has Duo disabled' do
        let(:governing_namespace) { create(:group, :with_duo_default_off) }

        before do
          stub_saas_features(gitlab_duo_saas_only: true)
        end

        it 'returns forbidden' do
          post_api

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response).to eq({ 'message' => 'GitLab Duo features are disabled for the billing namespace' })
        end
      end

      context 'when using API token' do
        before do
          allow_next_instance_of(Ai::ThirdPartyAgents::TokenService) do |service|
            allow(service).to receive(:direct_access_token).and_return(service_response)
          end

          headers["Authorization"] = "Bearer #{api_token.token}"
        end

        it 'returns successful response' do
          post_api
          expect(response).to have_gitlab_http_status(:created)
        end
      end
    end
  end
end
