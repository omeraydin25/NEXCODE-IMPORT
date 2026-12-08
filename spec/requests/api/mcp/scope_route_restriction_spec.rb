# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'mcp scope route restriction', feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:mcp_token) { create(:personal_access_token, user: user, scopes: [:mcp]) }

  before_all do
    project.add_maintainer(user)
  end

  def call_mcp_tool(token, name, arguments)
    post api('/mcp', personal_access_token: token), params: {
      jsonrpc: '2.0', method: 'tools/call', params: { name: name, arguments: arguments }, id: '1'
    }
  end

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true)
  end

  describe 'GET /projects/:id/pipelines' do
    it 'is rejected when called directly, naming the scopes that would authorize it', :aggregate_failures do
      get api("/projects/#{project.id}/pipelines", personal_access_token: mcp_token)

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['error']).to eq('insufficient_scope')
      expect(json_response['scope'].split).to include('api', 'read_api')
      expect(json_response['scope'].split).not_to include('mcp')
      expect(json_response['error_description']).to include('/api/v4/mcp: call its list_pipelines tool.')
      expect(response.headers['WWW-Authenticate']).to include('insufficient_scope', 'call its list_pipelines tool.')
      expect(response.headers['WWW-Authenticate']).not_to match(/scope="[^"]*\bmcp\b/)
    end

    it 'is rejected when a client sends a header that looks like the dispatch marker' do
      get api("/projects/#{project.id}/pipelines", personal_access_token: mcp_token),
        headers: { 'Gitlab-Mcp-Tool-Dispatch' => 'true' }

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'is allowed when the MCP server dispatches it' do
      call_mcp_tool(mcp_token, 'list_pipelines', { id: project.full_path })

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.dig('result', 'isError')).to be_falsey
    end

    it 'is rejected when called directly with an oauth token' do
      oauth_token = create(:oauth_access_token, user: user, scopes: [:mcp])

      get api("/projects/#{project.id}/pipelines", oauth_access_token: oauth_token)

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['error']).to eq('insufficient_scope')
    end

    it 'is allowed when called directly and another scope of the token authorizes it' do
      api_token = create(:personal_access_token, user: user, scopes: [:mcp, :read_api])

      get api("/projects/#{project.id}/pipelines", personal_access_token: api_token)

      expect(response).to have_gitlab_http_status(:ok)
    end

    context 'when restrict_mcp_scope_to_mcp_server is disabled' do
      before do
        stub_feature_flags(restrict_mcp_scope_to_mcp_server: false)
      end

      it 'is allowed when called directly, since this route is a registered mcp tool' do
        get api("/projects/#{project.id}/pipelines", personal_access_token: mcp_token)

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  # Duo sessions call the REST API directly with an ai_workflows + mcp OAuth token, and each
  # API class decides on its own whether ai_workflows covers a route.
  context 'with the ai_workflows + mcp token Duo sessions use, called directly' do
    let_it_be(:duo_token) { create(:oauth_access_token, user: user, scopes: [:ai_workflows, :mcp]) }

    it 'allows GET /projects/:id/pipelines, since ai_workflows covers it' do
      get api("/projects/#{project.id}/pipelines", oauth_access_token: duo_token)

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'rejects GET /projects/:id/pipeline_schedules, since only mcp covers it', :aggregate_failures do
      get api("/projects/#{project.id}/pipeline_schedules", oauth_access_token: duo_token)

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['error']).to eq('insufficient_scope')
      expect(json_response['error_description']).to include('call its list_pipeline_schedules tool.')
    end
  end

  describe 'GET /search' do
    it 'is rejected when called directly, naming the aggregated tool that serves it' do
      get api('/search', personal_access_token: mcp_token), params: { scope: 'projects', search: 'foo' }

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['error_description']).to include('/api/v4/mcp: call its search tool.')
    end
  end

  # Pipeline variables often hold credentials, and this route is not an mcp tool, so an
  # mcp-scoped token must not reach it even though it shares a verb with the tool routes.
  describe 'GET /projects/:id/pipelines/:pipeline_id/variables' do
    it 'is rejected, since this route is not a registered mcp tool' do
      get api("/projects/#{project.id}/pipelines/#{pipeline.id}/variables", personal_access_token: mcp_token)

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['error']).to eq('insufficient_scope')
    end
  end

  describe 'PUT /projects/:id/merge_requests/:merge_request_iid' do
    it 'is rejected when called directly, since the token is only for the MCP server' do
      put api("/projects/#{project.id}/merge_requests/#{merge_request.iid}", personal_access_token: mcp_token),
        params: { title: 'Updated title' }

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(merge_request.reload.title).not_to eq('Updated title')
    end

    context 'when restrict_mcp_scope_to_mcp_server is disabled' do
      before do
        stub_feature_flags(restrict_mcp_scope_to_mcp_server: false)
      end

      it 'is allowed when called directly, since this route is a registered mcp tool' do
        put api("/projects/#{project.id}/merge_requests/#{merge_request.iid}", personal_access_token: mcp_token),
          params: { title: 'Updated title' }

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    it 'refuses a quick action in the description', :aggregate_failures do
      put api("/projects/#{project.id}/merge_requests/#{merge_request.iid}", personal_access_token: mcp_token),
        params: { description: "text\n/merge" }, env: mcp_tool_dispatch_env

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['message']).to include('cannot be used with AI workflows')
      expect(merge_request.reload).to be_opened
    end
  end

  # Merging bypasses review requirements, and this route is not an mcp tool, so an
  # mcp-scoped token must not reach it even though it shares a verb with the tool route above.
  describe 'PUT /projects/:id/merge_requests/:merge_request_iid/merge' do
    it 'is rejected, since this route is not a registered mcp tool' do
      put api("/projects/#{project.id}/merge_requests/#{merge_request.iid}/merge", personal_access_token: mcp_token)

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['error']).to eq('insufficient_scope')
    end
  end

  describe 'mcp_request_origin log field' do
    before do
      allow(API::API::LOGGER).to receive(:info).and_call_original
    end

    it 'is external when an mcp-scoped token calls a tool route directly' do
      get api("/projects/#{project.id}/pipelines", personal_access_token: mcp_token)

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(API::API::LOGGER).to have_received(:info).with(hash_including(mcp_request_origin: 'external'))
    end

    it 'is mcp_server when the MCP server dispatches the tool route' do
      call_mcp_tool(mcp_token, 'list_pipelines', { id: project.full_path })

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response.dig('result', 'isError')).to be_falsey
      expect(API::API::LOGGER).to have_received(:info)
        .with(hash_including(mcp_request_origin: 'mcp_server')).at_least(:once)
    end

    it 'is not logged when another scope of the token authorizes the route' do
      api_token = create(:personal_access_token, user: user, scopes: [:mcp, :read_api])

      get api("/projects/#{project.id}/pipelines", personal_access_token: api_token)

      expect(response).to have_gitlab_http_status(:ok)
      expect(API::API::LOGGER).not_to have_received(:info).with(hash_including(:mcp_request_origin))
    end

    it 'is not logged when sudo authorizes the route', :enable_admin_mode do
      admin = create(:admin)
      sudo_token = create(:personal_access_token, user: admin, scopes: [:mcp, :sudo])

      get api("/projects/#{project.id}/pipelines", personal_access_token: sudo_token), params: { sudo: user.id }

      expect(response).to have_gitlab_http_status(:ok)
      expect(API::API::LOGGER).not_to have_received(:info).with(hash_including(:mcp_request_origin))
    end
  end
end
