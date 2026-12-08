# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::McpServers::ConfigureSlackService, feature_category: :integrations do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:admin) { create(:admin) }

  let(:current_user) { admin }
  let(:client_id) { 'gitlab-slack-app-id' }

  subject(:result) do
    described_class.new(organization: organization, current_user: current_user, client_id: client_id).execute
  end

  before do
    stub_feature_flags(ai_catalog_mcp_servers: false)
    stub_application_setting(instance_level_ai_beta_features_enabled: false, slack_app_id: client_id)
  end

  shared_examples 'does not configure the Slack MCP server' do
    it 'returns an error without creating an audit event', :aggregate_failures do
      expect { result }.to not_change { Ai::Catalog::McpServer.count }
        .and not_change { AuditEvents::InstanceAuditEvent.count }

      expect(result).to be_error
      expect(result.message).to eq(['Resource is unavailable'])
    end
  end

  describe '#execute' do
    context 'when an admin saves the settings in admin mode', :enable_admin_mode do
      it 'creates the Slack MCP server for the GitLab for Slack app without storing its secret', :aggregate_failures do
        expect { result }.to change { Ai::Catalog::McpServer.count }.by(1)

        expect(result).to be_success
        expect(result.payload[:mcp_server]).to have_attributes(
          organization: organization,
          created_by: admin,
          name: 'Slack',
          description: described_class::DESCRIPTION,
          url: 'https://mcp.slack.com/mcp',
          homepage_url: 'https://docs.slack.dev/ai/slack-mcp-server',
          transport: 'http',
          auth_type: 'oauth',
          oauth_client_id: 'gitlab-slack-app-id',
          oauth_client_secret: nil
        )
      end

      it 'creates an audit event', :aggregate_failures do
        expect { result }.to change { AuditEvents::InstanceAuditEvent.count }.by(1)

        mcp_server = result.payload[:mcp_server]
        expect(AuditEvents::InstanceAuditEvent.last).to have_attributes(
          author_id: admin.id,
          event_name: 'create_ai_catalog_mcp_server',
          target_type: 'Ai::Catalog::McpServer',
          target_details: "Slack (ID: #{mcp_server.id})",
          details: a_hash_including(custom_message: 'Created MCP server (URL: https://mcp.slack.com/mcp)')
        )
      end

      context 'when the client ID is invalid' do
        let(:client_id) { 'a' * 256 }

        it 'returns the validation errors', :aggregate_failures do
          expect { result }.not_to change { Ai::Catalog::McpServer.count }

          expect(result).to be_error
          expect(result.message).to eq(['Oauth client is too long (maximum is 255 characters)'])
        end
      end

      context 'when a Slack MCP server already exists' do
        let_it_be(:mcp_server) do
          create(:ai_catalog_mcp_server, :with_oauth,
            organization: organization, url: 'https://mcp.slack.com/mcp',
            description: 'Custom description', homepage_url: 'https://example.com/slack',
            oauth_client_id: 'old-slack-app-id', oauth_client_secret: 'old-secret')
        end

        it 'updates only its client ID instead of creating another', :aggregate_failures do
          expect { result }.not_to change { Ai::Catalog::McpServer.count }

          expect(result).to be_success
          expect(mcp_server.reload).to have_attributes(
            description: 'Custom description',
            homepage_url: 'https://example.com/slack',
            oauth_client_id: 'gitlab-slack-app-id',
            oauth_client_secret: 'old-secret'
          )
        end

        it 'creates an audit event', :aggregate_failures do
          expect { result }.to change { AuditEvents::InstanceAuditEvent.count }.by(1)

          expect(AuditEvents::InstanceAuditEvent.last).to have_attributes(
            author_id: admin.id,
            event_name: 'update_ai_catalog_mcp_server',
            target_type: 'Ai::Catalog::McpServer',
            target_details: "#{mcp_server.name} (ID: #{mcp_server.id})",
            details: a_hash_including(custom_message: 'Updated MCP server')
          )
        end

        context 'when the client ID is unchanged' do
          let(:client_id) { 'old-slack-app-id' }

          it 'does not audit it', :aggregate_failures do
            expect { result }.not_to change { AuditEvents::InstanceAuditEvent.count }

            expect(result).to be_success
            expect(result.payload[:mcp_server]).to eq(mcp_server)
          end
        end
      end

      context 'when slack_duo_mcp_server is disabled' do
        before do
          stub_feature_flags(slack_duo_mcp_server: false)
        end

        it_behaves_like 'does not configure the Slack MCP server'
      end
    end

    context 'when the admin is not in admin mode' do
      it_behaves_like 'does not configure the Slack MCP server'
    end

    context 'when the user is not an admin', :enable_admin_mode do
      let_it_be(:current_user) { create(:user, owner_of: organization) }

      it_behaves_like 'does not configure the Slack MCP server'
    end
  end
end
