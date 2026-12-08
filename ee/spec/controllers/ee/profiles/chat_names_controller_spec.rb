# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Profiles::ChatNamesController, :clean_gitlab_redis_shared_state, feature_category: :integrations do
  let_it_be(:user) { create(:user, organizations: [current_organization]) }
  let_it_be_with_reload(:mcp_server) do
    create(:ai_catalog_mcp_server, :with_oauth,
      organization: current_organization, url: Ai::Catalog::McpServers::SlackHelper::MCP_URL,
      oauth_client_id: 'gitlab-slack-app-id')
  end

  before do
    sign_in(user)
  end

  describe 'POST #create' do
    let(:chat_name_params) { { team_id: 'T123', chat_id: 'U123', chat_name: 'test_user' } }
    let(:token) { Gitlab::ChatNameToken.new.store!(chat_name_params) }
    let(:integration_accounts_path) { user_settings_integration_accounts_path }

    subject(:create_chat_name) { post :create, params: { token: token } }

    before do
      stub_application_setting(slack_app_id: 'gitlab-slack-app-id', instance_level_ai_beta_features_enabled: true)
      allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(user).and_return(true)
    end

    it 'continues to connect the Slack MCP server, then returns to the integration accounts' do
      create_chat_name

      expect(response).to redirect_to(
        oauth_mcp_connectors_connect_path(id: mcp_server.id, return_to: integration_accounts_path)
      )
    end

    shared_examples 'continues to the Slack MCP server' do
      it 'continues to connect the Slack MCP server' do
        create_chat_name

        expect(response).to redirect_to(
          oauth_mcp_connectors_connect_path(id: mcp_server.id, return_to: integration_accounts_path)
        )
      end
    end

    shared_examples 'redirects to the integration accounts' do
      it 'does not continue to the Slack MCP server' do
        create_chat_name

        expect(response).to redirect_to(integration_accounts_path)
      end
    end

    context 'when the Slack account is already linked to another user' do
      before do
        create(:chat_name, team_id: chat_name_params[:team_id], chat_id: chat_name_params[:chat_id])
      end

      it_behaves_like 'redirects to the integration accounts'
    end

    context 'when the account is not a Slack account' do
      let(:chat_name_params) { { team_id: 'mattermost-team', chat_id: 'mattermost-user', chat_name: 'test_user' } }

      it_behaves_like 'redirects to the integration accounts'
    end

    context 'when experiment and beta features are turned off' do
      before do
        stub_application_setting(instance_level_ai_beta_features_enabled: false)
      end

      it_behaves_like 'continues to the Slack MCP server'
    end

    context 'when slack_duo_mcp_server is disabled' do
      before do
        stub_feature_flags(slack_duo_mcp_server: false)
      end

      it_behaves_like 'redirects to the integration accounts'
    end

    context 'when AI Catalog MCP servers are not available to the user' do
      before do
        allow(::Ai::Catalog).to receive(:mcp_servers_available?).with(user).and_return(false)
      end

      it_behaves_like 'continues to the Slack MCP server'
    end

    context 'when the organization has no GitLab for Slack app MCP server' do
      before do
        stub_application_setting(slack_app_id: 'other-slack-app-id')
      end

      it_behaves_like 'redirects to the integration accounts'
    end

    context 'when the user already connected Slack' do
      let(:token_team_id) { 'T123' }

      before do
        create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user, organization: current_organization,
          token: 'xoxp-token')
        stub_request(:post, 'https://slack.com/api/auth.test')
          .to_return(status: 200, headers: { 'Content-Type' => 'application/json' },
            body: { ok: true, team_id: token_team_id }.to_json)
      end

      context 'in this workspace' do
        it_behaves_like 'redirects to the integration accounts'
      end

      context 'in another workspace' do
        let(:token_team_id) { 'T-other' }

        it_behaves_like 'continues to the Slack MCP server'
      end
    end
  end

  describe 'DELETE #destroy' do
    let(:team_id) { 'T123' }
    let(:chat_id) { 'U123' }
    let!(:chat_name) { create(:chat_name, user: user, team_id: team_id, chat_id: chat_id) }

    subject(:destroy_chat_name) { delete :destroy, params: { id: chat_name.id } }

    before do
      stub_application_setting(slack_app_id: 'gitlab-slack-app-id')
    end

    context 'when the user connected Slack' do
      before do
        create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user, organization: current_organization)
      end

      it 'disconnects the Slack MCP server' do
        expect_next_instance_of(Ai::Catalog::McpServers::RevokeTokenService,
          mcp_server: mcp_server, current_user: user) do |service|
          expect(service).to receive(:execute).and_return(ServiceResponse.success)
        end

        destroy_chat_name
      end

      context 'when the account is not a Slack account' do
        let(:team_id) { 'mattermost-team' }
        let(:chat_id) { 'mattermost-user' }

        it 'keeps the Slack MCP connection' do
          expect(Ai::Catalog::McpServers::RevokeTokenService).not_to receive(:new)

          destroy_chat_name
        end
      end
    end

    context 'when the user has not connected Slack' do
      it 'does not try to disconnect' do
        expect(Ai::Catalog::McpServers::RevokeTokenService).not_to receive(:new)

        destroy_chat_name
      end
    end
  end
end
