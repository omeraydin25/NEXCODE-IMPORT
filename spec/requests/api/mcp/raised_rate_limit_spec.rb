# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'MCP tools throttled by a raised service rate limit', :api, :clean_gitlab_redis_rate_limiting,
  feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public, maintainers: [user]) }
  let_it_be(:access_token) { create(:oauth_access_token, user: user, scopes: [:mcp]) }

  let(:throttled_message) { Gitlab::ApplicationRateLimiter.throttled_error_message }

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true, mcp_server_enabled: true)
  end

  def call_tool(name, arguments)
    post api('/mcp', user, oauth_access_token: access_token), params: {
      jsonrpc: '2.0', method: 'tools/call', id: '1',
      params: { name: name, arguments: arguments }
    }, as: :json

    expect(response).to have_gitlab_http_status(:ok)
    json_response.fetch('result')
  end

  def rate_limit_error(key)
    {
      'type' => 'rate_limited',
      'limit' => key.to_s,
      'retry_after_seconds' => Gitlab::ApplicationRateLimiter.period_for(key).to_i,
      'message' => throttled_message
    }
  end

  shared_examples 'a structured throttle result' do |key|
    it 'returns a rate_limited result, logs the throttled request, and does not report an exception' do
      allow(Gitlab::ErrorTracking).to receive(:track_exception)
      allow(Gitlab::ApplicationRateLimiter).to receive(:log_request).and_call_original

      result = throttled_call

      expect(result['isError']).to be(true)
      expect(result['content'].first['text']).not_to include('Tool execution failed')
      expect(result['structuredContent']).to eq('error' => rate_limit_error(key))
      expect(Gitlab::ErrorTracking).not_to have_received(:track_exception)
      expect(Gitlab::ApplicationRateLimiter).to have_received(:log_request)
        .with(anything, :"#{key}_request_limit", user)
    end
  end

  describe 'save_work_item create' do
    let(:arguments) { { project_id: project.id.to_s, title: 'Throttled', type_name: 'Issue' } }
    let(:throttled_call) { call_tool('save_work_item', arguments) }

    before do
      stub_application_setting(issues_create_limit: 1)

      # The first create uses the only request the limit allows.
      call_tool('save_work_item', arguments)
    end

    it_behaves_like 'a structured throttle result', :issues_create
  end

  describe 'save_note resolve_discussion' do
    let_it_be(:merge_request) { create(:merge_request, source_project: project, author: user) }
    let_it_be(:note) { create(:discussion_note_on_merge_request, noteable: merge_request, project: project) }
    let_it_be(:first_note) { create(:discussion_note_on_merge_request, noteable: merge_request, project: project) }

    let(:throttled_call) { resolve(note) }

    def resolve(target)
      call_tool('save_note', {
        url: Gitlab::Routing.url_helpers.project_merge_request_url(project, merge_request),
        method: 'resolve_discussion', discussion_id: target.reload.discussion.id, resolved: true
      })
    end

    before do
      stub_application_setting(discussions_resolve_limit: 1)

      # The first resolve uses the only request the limit allows.
      resolve(first_note)
    end

    it_behaves_like 'a structured throttle result', :discussions_resolve
  end
end
