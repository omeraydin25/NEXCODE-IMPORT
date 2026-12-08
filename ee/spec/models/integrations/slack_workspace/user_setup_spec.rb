# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Integrations::SlackWorkspace::UserSetup, feature_category: :integrations do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }
  let_it_be(:user) { create(:user, organizations: [organization]) }
  let_it_be(:mcp_server) do
    create(:ai_catalog_mcp_server, :with_oauth, organization: organization,
      url: Ai::Catalog::McpServers::SlackHelper::MCP_URL, oauth_client_id: 'gitlab-slack-app-id')
  end

  let(:flow_reference) { 'slack_assistant/v1' }

  subject(:setup) { described_class.new(user: user, namespace: group, flow_reference: flow_reference) }

  before do
    stub_application_setting(slack_app_id: 'gitlab-slack-app-id')
  end

  describe '#slack_context' do
    it 'is not connected' do
      expect(setup.slack_context).to eq(:not_connected)
    end

    context 'when the user has connected Slack' do
      before do
        create(:ai_catalog_mcp_servers_user, mcp_server: mcp_server, user: user, organization: organization)
      end

      it 'is connected' do
        expect(setup.slack_context).to eq(:connected)
      end
    end

    shared_examples 'Slack context is unavailable' do
      it 'is unavailable' do
        expect(setup.slack_context).to eq(:unavailable)
      end
    end

    context 'when the flow does not use Slack context' do
      let(:flow_reference) { 'developer/v1' }

      it_behaves_like 'Slack context is unavailable'
    end

    context 'when the group blocked the Slack MCP server' do
      before do
        create(:ai_catalog_mcp_server_block, namespace: group, mcp_server: mcp_server, organization: organization)
      end

      it_behaves_like 'Slack context is unavailable'
    end

    context 'when slack_duo_mcp_server is disabled' do
      before do
        stub_feature_flags(slack_duo_mcp_server: false)
      end

      it_behaves_like 'Slack context is unavailable'
    end

    context 'when mcp_client is disabled' do
      before do
        stub_feature_flags(mcp_client: false)
      end

      it 'is not connected' do
        expect(setup.slack_context).to eq(:not_connected)
      end
    end

    context 'without the GitLab for Slack app MCP server' do
      before do
        stub_application_setting(slack_app_id: 'another-slack-app-id')
      end

      it_behaves_like 'Slack context is unavailable'
    end
  end

  describe '#connect_url' do
    it "leads to Slack's consent page in a link Slack can render" do
      expect(setup.connect_url).to end_with("/oauth/mcp_connectors/connect?id=#{mcp_server.id}")
      expect(SlackMarkdownSanitizer.format_links("[connect](#{setup.connect_url})"))
        .to eq("<#{setup.connect_url}|connect>")
    end
  end
end
