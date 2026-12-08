# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::McpServers::RefreshTokenService, feature_category: :workflow_catalog do
  let_it_be(:mcp_server) { create(:ai_catalog_mcp_server, :with_oauth) }
  let_it_be(:user) { create(:user) }

  let(:new_expires_at_unix) { 1.hour.from_now.to_i }
  let(:new_access_token) do
    instance_double(OAuth2::AccessToken, token: 'new-access-token', refresh_token: 'new-refresh-token',
      expires_at: new_expires_at_unix)
  end

  let(:existing_token) { instance_double(OAuth2::AccessToken, refresh!: new_access_token) }
  let(:oauth_client) { instance_double(OAuth2::Client) }
  let(:registration) { instance_double(::Gitlab::Oauth::DynamicRegistrationClient) }

  subject(:result) do
    described_class.new(mcp_server: mcp_server, current_user: user).execute
  end

  before do
    allow(::Gitlab::Oauth::DynamicRegistrationClient).to receive(:new).and_return(registration)
    allow(OAuth2::Client).to receive(:new).and_return(oauth_client)
    allow(OAuth2::AccessToken).to receive(:new).and_return(existing_token)
    allow(registration).to receive_messages(
      discover_auth_server_url: 'https://auth.example.com',
      discover_metadata: {
        'authorization_endpoint' => 'https://auth.example.com/oauth/authorize',
        'token_endpoint' => 'https://auth.example.com/oauth/token'
      }
    )
  end

  describe '#execute' do
    context 'when the user has no token record' do
      it 'returns an error' do
        expect(result).to be_error
        expect(result.message).to eq('No token found for this MCP server')
      end
    end

    context 'when the user has a token record but no refresh token' do
      let_it_be(:mcp_server_user) do
        create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user, refresh_token: nil)
      end

      it 'returns an error' do
        expect(result).to be_error
        expect(result.message).to eq('No refresh token available')
      end
    end

    context 'when the MCP server uses the GitLab for Slack app' do
      let_it_be(:mcp_server) do
        create(:ai_catalog_mcp_server, :with_oauth,
          url: Ai::Catalog::McpServers::SlackHelper::MCP_URL, oauth_client_id: 'gitlab-slack-app-id',
          oauth_client_secret: nil)
      end

      before_all do
        create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user, refresh_token: 'old-refresh-token')
      end

      before do
        stub_application_setting(slack_app_id: 'gitlab-slack-app-id', slack_app_secret: 'gitlab-slack-app-secret')
      end

      it 'uses the GitLab for Slack app secret from the application settings' do
        expect(OAuth2::Client).to receive(:new).with(
          'gitlab-slack-app-id', 'gitlab-slack-app-secret', anything
        ).and_return(oauth_client)

        result
      end
    end

    context 'when the user has a valid refresh token' do
      let_it_be(:mcp_server_user) do
        create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user,
          token: 'old-access-token', refresh_token: 'old-refresh-token')
      end

      it 'returns success with the new token in the payload' do
        expect(result).to be_success
        expect(result.payload[:token]).to eq('new-access-token')
      end

      it 'updates the stored access token' do
        result

        expect(mcp_server_user.reload.token).to eq('new-access-token')
      end

      it 'updates the stored refresh token when a new one is returned' do
        result

        expect(mcp_server_user.reload.refresh_token).to eq('new-refresh-token')
      end

      it 'updates expires_at from the new token' do
        result

        expect(mcp_server_user.reload.expires_at).to be_within(1.second).of(Time.zone.at(new_expires_at_unix))
      end

      it 'uses basic auth when the server does not list its supported methods' do
        expect(OAuth2::Client).to receive(:new).with(
          mcp_server.oauth_client_id, mcp_server.oauth_client_secret, hash_including(auth_scheme: :basic_auth)
        ).and_return(oauth_client)

        result
      end

      context 'when the server only supports client_secret_post' do
        before do
          allow(registration).to receive(:discover_metadata).and_return(
            'authorization_endpoint' => 'https://auth.example.com/oauth/authorize',
            'token_endpoint' => 'https://auth.example.com/oauth/token',
            'token_endpoint_auth_methods_supported' => ['client_secret_post']
          )
        end

        it 'sends the client credentials in the request body' do
          expect(OAuth2::Client).to receive(:new).with(
            mcp_server.oauth_client_id, mcp_server.oauth_client_secret, hash_including(auth_scheme: :request_body)
          ).and_return(oauth_client)

          result
        end
      end

      context 'when the server does not return a new refresh token' do
        let(:new_access_token) do
          instance_double(OAuth2::AccessToken, token: 'new-access-token', refresh_token: nil,
            expires_at: new_expires_at_unix)
        end

        it 'retains the existing refresh token' do
          result

          expect(mcp_server_user.reload.refresh_token).to eq('old-refresh-token')
        end
      end

      context 'when the new token has no expiry' do
        let(:new_access_token) do
          instance_double(OAuth2::AccessToken, token: 'new-access-token', refresh_token: 'new-refresh-token',
            expires_at: nil)
        end

        it 'sets expires_at to nil' do
          result

          expect(mcp_server_user.reload.expires_at).to be_nil
        end
      end

      context 'when the token refresh call raises an OAuth2::Error' do
        before do
          fake_response = instance_double(Faraday::Response, headers: {}, body: '', status: 401)
          allow(existing_token).to receive(:refresh!).and_raise(
            OAuth2::Error.new(OAuth2::Response.new(fake_response))
          )
        end

        it 'returns an error' do
          expect(result).to be_error
          expect(result.message).to include('Failed to refresh token')
        end

        it 'does not update the stored token' do
          result

          expect(mcp_server_user.reload.token).to eq('old-access-token')
        end
      end

      context 'when saving the refreshed token fails' do
        before do
          allow_next_found_instance_of(Ai::Catalog::McpServersUser) do |instance|
            allow(instance).to receive(:update).and_return(false)
          end
        end

        it 'returns an error' do
          expect(result).to be_error
          expect(result.message).to eq('Failed to store refreshed token')
        end
      end

      describe 'requesting the token from the token endpoint' do
        let(:token_endpoint) { 'https://auth.example.com/oauth/token' }
        let(:internal_endpoint) { 'http://127.0.0.1:9200/oauth/token' }
        let(:token_response) do
          {
            status: 200,
            headers: { 'Content-Type' => 'application/json' },
            body: { access_token: 'new-access-token', refresh_token: 'new-refresh-token', expires_in: 3600 }.to_json
          }
        end

        before do
          allow(OAuth2::Client).to receive(:new).and_call_original
          allow(OAuth2::AccessToken).to receive(:new).and_call_original
          allow(registration).to receive(:discover_metadata).and_return(
            'authorization_endpoint' => 'https://auth.example.com/oauth/authorize',
            'token_endpoint' => token_endpoint
          )
        end

        shared_examples 'a failed token refresh' do
          it 'returns an error and keeps the stored token', :aggregate_failures do
            expect(result).to be_error
            expect(result.message).to include('Failed to refresh token')
            expect(mcp_server_user.reload.token).to eq('old-access-token')
          end
        end

        shared_examples 'a blocked token refresh' do
          it_behaves_like 'a failed token refresh'

          it 'does not request the internal address' do
            result

            expect(a_request(:any, internal_endpoint)).not_to have_been_made
          end
        end

        context 'when the token endpoint is public' do
          before do
            stub_dns(token_endpoint, ip_address: '93.184.216.34', port: 443)
            stub_request(:post, token_endpoint).to_return(token_response)
          end

          it 'stores the new token', :aggregate_failures do
            expect(result).to be_success
            expect(mcp_server_user.reload.token).to eq('new-access-token')
          end

          context 'when the token endpoint redirects to an internal address' do
            before do
              stub_request(:post, token_endpoint).to_return(status: 307, headers: { 'Location' => internal_endpoint })
            end

            it_behaves_like 'a blocked token refresh'
          end

          context 'when the token endpoint times out' do
            before do
              stub_request(:post, token_endpoint).to_timeout
            end

            it_behaves_like 'a failed token refresh'
          end
        end

        context 'when the token endpoint is internal' do
          let(:token_endpoint) { internal_endpoint }

          it_behaves_like 'a blocked token refresh'

          context 'when local requests are allowed' do
            before do
              stub_application_setting(allow_local_requests_from_web_hooks_and_services: true)
              stub_request(:post, token_endpoint).to_return(token_response)
            end

            it 'stores the new token' do
              expect(result).to be_success
            end
          end
        end
      end
    end
  end
end
