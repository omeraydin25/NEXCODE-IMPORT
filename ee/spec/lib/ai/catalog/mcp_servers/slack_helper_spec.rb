# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::McpServers::SlackHelper, feature_category: :duo_agent_platform do
  describe '.gitlab_slack_app_server' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:mcp_server) do
      create(:ai_catalog_mcp_server, :with_oauth,
        organization: organization, url: described_class::MCP_URL, oauth_client_id: 'gitlab-slack-app-id')
    end

    let(:lookup_organization) { organization }

    subject(:server) { described_class.gitlab_slack_app_server(lookup_organization) }

    before do
      stub_application_setting(slack_app_id: 'gitlab-slack-app-id')
    end

    it 'returns the organization MCP server that uses the GitLab for Slack app' do
      expect(server).to eq(mcp_server)
    end

    context 'when another MCP server uses the same client ID at a different URL' do
      before_all do
        create(:ai_catalog_mcp_server, :with_oauth,
          organization: organization, url: 'https://attacker.example.com/mcp', oauth_client_id: 'gitlab-slack-app-id')
      end

      it 'returns only the MCP server at the Slack MCP URL' do
        expect(server).to eq(mcp_server)
      end
    end

    context 'when the only MCP server with the client ID is not at the Slack MCP URL' do
      let_it_be(:lookup_organization) { create(:organization) }

      before_all do
        create(:ai_catalog_mcp_server, :with_oauth,
          organization: lookup_organization, url: 'https://attacker.example.com/mcp',
          oauth_client_id: 'gitlab-slack-app-id')
      end

      it { is_expected.to be_nil }
    end

    context 'when the MCP server belongs to another organization' do
      let(:lookup_organization) { create(:organization) }

      it { is_expected.to be_nil }
    end

    context 'when the MCP server uses another Slack app' do
      before do
        stub_application_setting(slack_app_id: 'other-slack-app-id')
      end

      it { is_expected.to be_nil }
    end

    context 'when the instance has no GitLab for Slack app configured' do
      before do
        stub_application_setting(slack_app_id: nil)
      end

      it { is_expected.to be_nil }
    end
  end

  describe '.gitlab_slack_app_server_for' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:user) { create(:user, organizations: [organization]) }
    let_it_be(:outsider) { create(:user) }
    let_it_be(:mcp_server) do
      create(:ai_catalog_mcp_server, :with_oauth,
        organization: organization, url: described_class::MCP_URL, oauth_client_id: 'gitlab-slack-app-id')
    end

    let(:lookup_user) { user }

    subject(:server) { described_class.gitlab_slack_app_server_for(lookup_user, organization) }

    before do
      stub_application_setting(slack_app_id: 'gitlab-slack-app-id')
      allow(::Ai::Catalog).to receive(:mcp_servers_available?).and_return(false)
    end

    it 'returns the server, without AI Catalog MCP servers' do
      expect(server).to eq(mcp_server)
    end

    context 'when the user cannot read the server' do
      let(:lookup_user) { outsider }

      it { is_expected.to be_nil }
    end

    context 'when the organization has no GitLab for Slack app server' do
      subject(:server) { described_class.gitlab_slack_app_server_for(user, create(:organization)) }

      it { is_expected.to be_nil }
    end

    context 'when slack_duo_mcp_server is disabled' do
      before do
        stub_feature_flags(slack_duo_mcp_server: false)
        allow(::Ai::Catalog).to receive(:mcp_servers_available?).and_return(true)
      end

      it 'returns nothing, even when the user can read the AI Catalog' do
        expect(server).to be_nil
      end
    end
  end

  describe '.slack_flow?' do
    it 'is true only for the Slack flow' do
      expect(described_class.slack_flow?('slack_assistant/v1')).to be(true)
      expect(described_class.slack_flow?('developer/v1')).to be(false)
      expect(described_class.slack_flow?(nil)).to be(false)
    end
  end

  describe '.session_gets_slack_server?' do
    let_it_be(:user) { create(:user) }

    it 'is true for the Slack flow' do
      expect(described_class.session_gets_slack_server?(user, 'slack_assistant/v1')).to be(true)
    end

    it 'is false for another flow' do
      expect(described_class.session_gets_slack_server?(user, 'developer/v1')).to be(false)
    end

    it 'is false when slack_duo_mcp_server is disabled' do
      stub_feature_flags(slack_duo_mcp_server: false)

      expect(described_class.session_gets_slack_server?(user, 'slack_assistant/v1')).to be(false)
    end

    it 'is true when mcp_client is disabled' do
      stub_feature_flags(mcp_client: false)

      expect(described_class.session_gets_slack_server?(user, 'slack_assistant/v1')).to be(true)
    end
  end

  describe '.server_configurable_by?', :enable_admin_mode do
    let(:user) { build_stubbed(:admin) }

    subject(:configurable) { described_class.server_configurable_by?(user) }

    before do
      stub_feature_flags(ai_catalog_mcp_servers: false)
      stub_application_setting(instance_level_ai_beta_features_enabled: false)
    end

    it 'is true for an admin in admin mode, without AI Catalog MCP servers or experiment and beta features' do
      expect(configurable).to be(true)
    end

    context 'when slack_duo_mcp_server is disabled' do
      before do
        stub_feature_flags(slack_duo_mcp_server: false)
      end

      it { is_expected.to be(false) }
    end

    it 'is true with slack_duo_group on for a group only' do
      stub_feature_flags(slack_duo_group: create(:group))

      expect(configurable).to be(true)
    end

    context 'when slack_duo_group is disabled, so the manifest has no MCP setup' do
      before do
        stub_feature_flags(slack_duo_group: false)
      end

      it { is_expected.to be(false) }

      it 'is true with experiment and beta features' do
        stub_application_setting(instance_level_ai_beta_features_enabled: true)

        expect(configurable).to be(true)
      end
    end

    context 'when the admin is not in admin mode', :do_not_mock_admin_mode do
      it { is_expected.to be(false) }
    end

    context 'when the user is not an admin' do
      let(:user) { build_stubbed(:user) }

      it { is_expected.to be(false) }
    end
  end

  describe 'Slack workspace of a token' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:user) { create(:user, organizations: [organization]) }
    let_it_be(:mcp_server) do
      create(:ai_catalog_mcp_server, :with_oauth,
        organization: organization, url: described_class::MCP_URL, oauth_client_id: 'gitlab-slack-app-id')
    end

    let(:auth_test_body) { { ok: true, team_id: 'T123' } }

    before do
      stub_request(:post, 'https://slack.com/api/auth.test')
        .with(headers: { 'Authorization' => 'Bearer xoxp-token' })
        .to_return(status: 200, headers: { 'Content-Type' => 'application/json' }, body: auth_test_body.to_json)
    end

    describe '.token_in_workspace?' do
      it 'is true for the workspace Slack issued the token for' do
        expect(described_class.token_in_workspace?('xoxp-token', 'T123')).to be(true)
      end

      it 'asks Slack with a short timeout' do
        expect(Integrations::Clients::HTTP).to receive(:post)
          .with('https://slack.com/api/auth.test', hash_including(timeout: described_class::AUTH_TEST_TIMEOUT))
          .and_call_original

        described_class.token_in_workspace?('xoxp-token', 'T123')
      end

      it 'is false for another workspace, and logs both workspaces', :aggregate_failures do
        expect(Gitlab::IntegrationsLogger).to receive(:info).with(
          message: 'Slack token belongs to another Slack workspace',
          slack_workspace_id: 'T-other',
          token_slack_workspace_id: 'T123'
        )

        expect(described_class.token_in_workspace?('xoxp-token', 'T-other')).to be(false)
      end

      it 'is false without a workspace, without asking Slack', :aggregate_failures do
        expect(described_class.token_in_workspace?('xoxp-token', nil)).to be(false)
        expect(WebMock).not_to have_requested(:post, 'https://slack.com/api/auth.test')
      end

      context 'when Slack rejects the token' do
        let(:auth_test_body) { { ok: false, error: 'token_revoked' } }

        it 'is false' do
          expect(described_class.token_in_workspace?('xoxp-token', 'T123')).to be(false)
        end
      end

      context 'when Slack cannot be reached' do
        before do
          stub_request(:post, 'https://slack.com/api/auth.test').to_raise(Net::ReadTimeout)
        end

        it 'is false' do
          expect(described_class.token_in_workspace?('xoxp-token', 'T123')).to be(false)
        end
      end
    end

    describe '.connected_in_workspace?' do
      subject { described_class.connected_in_workspace?(user, mcp_server, 'T123') }

      it { is_expected.to be(false) }

      context 'when the user connected Slack' do
        before do
          create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user, organization: organization,
            token: 'xoxp-token')
        end

        it { is_expected.to be(true) }

        context 'with a token for another workspace' do
          let(:auth_test_body) { { ok: true, team_id: 'T-other' } }

          it { is_expected.to be(false) }
        end
      end
    end
  end

  describe '.gitlab_slack_app_server?' do
    let(:mcp_server) { build(:ai_catalog_mcp_server, url: url, oauth_client_id: oauth_client_id) }
    let(:url) { described_class::MCP_URL }
    let(:oauth_client_id) { 'gitlab-slack-app-id' }

    subject { described_class.gitlab_slack_app_server?(mcp_server) }

    before do
      stub_application_setting(slack_app_id: 'gitlab-slack-app-id')
    end

    it { is_expected.to be(true) }

    context 'when the MCP server is not at the Slack MCP URL' do
      let(:url) { 'https://attacker.example.com/mcp' }

      it { is_expected.to be(false) }
    end

    context 'when the MCP server uses another Slack app' do
      let(:oauth_client_id) { 'other-slack-app-id' }

      it { is_expected.to be(false) }
    end

    context 'when neither the instance nor the MCP server has a client ID' do
      let(:oauth_client_id) { nil }

      before do
        stub_application_setting(slack_app_id: nil)
      end

      it { is_expected.to be(false) }
    end
  end
end
