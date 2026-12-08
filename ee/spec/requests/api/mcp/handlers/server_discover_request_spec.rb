# frozen_string_literal: true

require "spec_helper"

RSpec.describe API::Mcp::Handlers::ServerDiscoverRequest, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:access_token) { create(:oauth_access_token, user: user, scopes: [:mcp]) }

  let(:meta) do
    {
      API::Helpers::Mcp::RequestMeta::PROTOCOL_VERSION_KEY => '2026-07-28',
      API::Helpers::Mcp::RequestMeta::CLIENT_CAPABILITIES_KEY => {}
    }
  end

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true)
    stub_licensed_features(ai_workflows: true)
    ::Ai::Setting.for_organization(user.organization)
      .update!(feature_settings: { duo_agent_platform_enabled: true })
  end

  def post_discover
    post api('/mcp', user, oauth_access_token: access_token),
      params: { jsonrpc: '2.0', method: 'server/discover', id: '1', params: { _meta: meta } }.to_json,
      headers: { 'Content-Type' => 'application/json' }
  end

  context 'when the user can use the GitLab Duo Agent Platform' do
    before do
      purchase = create(:gitlab_subscription_add_on_purchase, :self_managed, :duo_enterprise)
      create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: purchase)
    end

    it 'sends the same instructions as initialize', :aggregate_failures do
      post_discover

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['result']['instructions'])
        .to eq(API::Mcp::Handlers::InitializeRequest.server_instructions(user))
      expect(json_response['result']['instructions']).to include('get_user_memory')
    end
  end

  context 'when the user cannot use the GitLab Duo Agent Platform' do
    it 'leaves instructions out of the result', :aggregate_failures do
      post_discover

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['result']).not_to have_key('instructions')
    end
  end
end
