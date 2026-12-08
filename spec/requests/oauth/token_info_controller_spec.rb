# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Oauth::TokenInfoController, feature_category: :system_access do
  describe 'GET /oauth/token/info' do
    context 'when the user is not authenticated' do
      it 'responds with a 401' do
        get oauth_token_info_path

        expect(response).to have_gitlab_http_status(:unauthorized)
        expect(json_response).to include('error' => 'invalid_token')
      end
    end

    context 'when the request is valid' do
      let(:application) { create(:oauth_application, scopes: 'api') }
      let(:access_token) do
        create(:oauth_access_token, expires_in: 5.minutes, application: application)
      end

      before do
        freeze_time
      end

      it 'responds with the token info' do
        get oauth_token_info_path, params: { access_token: access_token.plaintext_token }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to eq(
          'scope' => %w[api],
          'scopes' => %w[api],
          'created_at' => access_token.created_at.to_i,
          'expires_in' => access_token.expires_in,
          'application' => { 'uid' => application.uid },
          'resource_owner_id' => access_token.resource_owner_id,
          'expires_in_seconds' => access_token.expires_in
        )
      end
    end

    context 'when the doorkeeper_token is not recognised' do
      it 'responds with a 401' do
        get oauth_token_info_path, params: { access_token: 'unknown_token' }

        expect(response).to have_gitlab_http_status(:unauthorized)
        expect(json_response).to include('error' => 'invalid_token')
      end
    end

    context 'when the token is expired' do
      let(:access_token) do
        create(:oauth_access_token, created_at: 2.days.ago, expires_in: 10.minutes)
      end

      it 'responds with a 401' do
        get oauth_token_info_path, params: { access_token: access_token.plaintext_token }

        expect(response).to have_gitlab_http_status(:unauthorized)
        expect(json_response).to include('error' => 'invalid_token')
      end
    end

    context 'when the token is revoked' do
      let(:access_token) { create(:oauth_access_token, revoked_at: 2.days.ago) }

      it 'responds with a 401' do
        get oauth_token_info_path, params: { access_token: access_token.plaintext_token }

        expect(response).to have_gitlab_http_status(:unauthorized)
        expect(json_response).to include('error' => 'invalid_token')
      end
    end

    context 'with an IAM-issued token' do
      include_context 'with IAM authentication setup'

      let_it_be_with_reload(:user) { create(:user) }

      let(:expires_at) { 5.minutes.from_now }
      let(:iam_token) do
        create_iam_access_token(user: user, issuer: iam_issuer, private_key: private_key, kid: kid,
          scopes: %w[api], expires_at: expires_at)
      end

      def get_token_info(token = iam_token)
        get oauth_token_info_path, headers: { 'Authorization' => "Bearer #{token}" }
      end

      before do
        freeze_time
      end

      it 'responds with the token info', :aggregate_failures do
        get_token_info

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to eq(
          'scope' => %w[api],
          'scopes' => %w[api],
          'created_at' => Time.current.to_i,
          'expires_in' => 5.minutes.to_i,
          'application' => { 'uid' => nil },
          'resource_owner_id' => user.id,
          'expires_in_seconds' => 5.minutes.to_i
        )
      end

      context 'when the token is expired' do
        let(:expires_at) { 1.minute.ago }

        it 'responds with a 401', :aggregate_failures do
          get_token_info

          expect(response).to have_gitlab_http_status(:unauthorized)
          expect(json_response).to include('error' => 'invalid_token')
        end
      end

      context 'when the token is revoked' do
        before do
          stub_iam_revocation_check(revoked: true)
        end

        it 'responds with a 401' do
          get_token_info

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when IAM cannot check the revocation' do
        before do
          stub_iam_revocation_check_failure
        end

        it 'responds with a 401', :aggregate_failures do
          get_token_info

          expect(response).to have_gitlab_http_status(:unauthorized)
          expect(json_response).to include('error' => 'invalid_token')
        end
      end

      context 'when the user is blocked' do
        before do
          user.block!
        end

        it 'responds with a 401' do
          get_token_info

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the iam_svc_oauth feature flag is disabled' do
        before do
          stub_feature_flags(iam_svc_oauth: false)
        end

        it 'responds with a 401' do
          get_token_info

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'with a token signed by an unknown key' do
        let(:iam_token) do
          create_iam_access_token(user: user, issuer: iam_issuer, private_key: OpenSSL::PKey::RSA.new(2048),
            kid: kid, scopes: %w[api])
        end

        it 'responds with a 401' do
          get_token_info

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end
    end
  end

  it 'includes Two-factor enforcement concern' do
    expect(described_class.included_modules.include?(EnforcesTwoFactorAuthentication)).to be(true)
  end
end
