# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::DependencyProxyAuthController, feature_category: :container_registry do
  include DependencyProxyHelpers

  describe 'GET /v2' do
    subject(:authenticate) { get v2_path, headers: headers }

    let(:headers) { {} }

    context 'without JWT' do
      it 'returns unauthorized with oauth realm', :aggregate_failures do
        authenticate

        expect(response).to have_gitlab_http_status(:unauthorized)
        expect(response.headers['WWW-Authenticate']).to eq DependencyProxy::Registry.authenticate_header
      end
    end

    context 'with JWT' do
      let(:jwt) { build_jwt(user) }
      let(:token_header) { "Bearer #{jwt.encoded}" }

      let(:headers) { { 'Authorization' => token_header } }

      context 'with valid JWT' do
        context 'with a user' do
          let_it_be(:user) { create(:user) }

          it 'returns success' do
            authenticate

            expect(response).to have_gitlab_http_status(:success)
          end
        end

        context 'with a group bot user' do
          let_it_be(:bot_user) { create(:user, :project_bot) }
          let_it_be(:user) { create(:personal_access_token, user: bot_user) }

          it 'returns success' do
            authenticate

            expect(response).to have_gitlab_http_status(:success)
          end
        end

        context 'with a service account user' do
          let_it_be(:service_account_user) { create(:user, :service_account) }
          let_it_be(:user) { create(:personal_access_token, user: service_account_user) }

          it 'returns success' do
            authenticate

            expect(response).to have_gitlab_http_status(:success)
          end
        end

        context 'with a deploy token' do
          let_it_be(:user) { create(:deploy_token) }

          it 'returns success' do
            authenticate

            expect(response).to have_gitlab_http_status(:success)
          end
        end
      end

      context 'with invalid JWT' do
        context 'with a bad user' do
          let(:jwt) { build_jwt(instance_double(User, id: 999)) }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with a token with no user id' do
          let(:token_header) { "Bearer #{build_jwt.encoded}" }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with an expired token' do
          let_it_be(:user) { create(:user) }

          let(:jwt) { build_jwt(user, expire_time: Time.zone.now - 1.hour) }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with a group bot user from an expired token' do
          let_it_be(:user) { create(:user, :project_bot) }

          let(:jwt) { build_jwt(user, expire_time: Time.zone.now - 1.hour) }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with a service account user from an expired token' do
          let_it_be(:user) { create(:user, :service_account) }

          let(:jwt) { build_jwt(user, expire_time: Time.zone.now - 1.hour) }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with an expired deploy token' do
          let_it_be(:user) { create(:deploy_token, :expired) }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with a revoked deploy token' do
          let_it_be(:user) { create(:deploy_token, :revoked) }

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end

        context 'with virtual_registry service_type' do
          let_it_be(:user) { create(:user) }
          let(:jwt) do
            build_jwt(user, service_type: ::Auth::ContainerProxyAuthenticationService::SERVICE_TYPE_VIRTUAL_REGISTRY)
          end

          it 'returns unauthorized' do
            authenticate

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end
      end
    end
  end
end
