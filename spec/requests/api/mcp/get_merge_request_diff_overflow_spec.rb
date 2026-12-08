# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'get_merge_request diff overflow', feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, developers: [user]) }
  let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:access_token) { create(:oauth_access_token, user: user, scopes: [:mcp]) }

  let(:params) do
    {
      jsonrpc: '2.0',
      method: 'tools/call',
      params: {
        name: 'get_merge_request',
        arguments: {
          project_id: project.full_path,
          merge_request_iid: merge_request.iid,
          include: ['diffs'],
          detail: 'full_patch'
        }
      },
      id: '1'
    }
  end

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true, diff_max_lines: 150, diff_max_files: 1000)
  end

  it 'returns diff overflow and a system instruction through POST /api/v4/mcp', :aggregate_failures do
    post api('/mcp', user, oauth_access_token: access_token), params: params, as: :json

    expect(response).to have_gitlab_http_status(:ok)
    result = json_response['result']
    content = result['structuredContent']

    expect(result['isError']).to be(false)
    expect(merge_request.merge_request_diff).to be_overflow
    expect(content['diffsOverflow']).to be(true)
    expect(content.dig('diffs', 'nodes').size).to be < content['diffStats'].size
    expect(content['system_instruction']).to eq(Mcp::Tools::MergeRequests::GetMergeRequestTool::DIFF_OVERFLOW_INSTRUCTION)
    expect(Gitlab::Json::SafeParser.parse(result['content'].first['text'])).to eq(content)
  end

  it 'preserves stored overflow through the terminal patch page', :aggregate_failures do
    stored_paths = merge_request.merge_request_diff.merge_request_diff_files.map(&:new_path)
    expect(merge_request.merge_request_diff).to be_overflow
    expect(stored_paths.size).to be > 1
    params[:params][:arguments][:diffs_first] = 1

    pages = stored_paths.map do
      post api('/mcp', user, oauth_access_token: access_token), params: params, as: :json

      expect(response).to have_gitlab_http_status(:ok)
      result = json_response['result']
      content = result['structuredContent']

      expect(result['isError']).to be(false)
      expect(content['diffsOverflow']).to be(true)
      expect(content['system_instruction']).to eq(Mcp::Tools::MergeRequests::GetMergeRequestTool::DIFF_OVERFLOW_INSTRUCTION)
      expect(content.dig('diffs', 'nodes').size).to eq(1)
      expect(Gitlab::Json::SafeParser.parse(result['content'].first['text'])).to eq(content)

      params[:params][:arguments][:diffs_after] = content.dig('diffs', 'pageInfo', 'endCursor')
      content
    end

    expect(pages.map { |page| page.dig('diffs', 'pageInfo', 'hasNextPage') })
      .to eq(Array.new(stored_paths.size - 1, true) + [false])
    expect(pages[0...-1].map { |page| page.dig('diffs', 'pageInfo', 'endCursor') })
      .to all(be_present)
    expect(pages.flat_map { |page| page.dig('diffs', 'nodes').pluck('newPath') }).to match_array(stored_paths)
    expect(pages.pluck('diffHeadSha').uniq).to eq([merge_request.diff_head_sha])
    expect(pages.pluck('diffStats').uniq.size).to eq(1)
    expect(stored_paths.size).to be < pages.last['diffStats'].size
  end
end
