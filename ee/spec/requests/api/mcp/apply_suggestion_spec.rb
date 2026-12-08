# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'apply_suggestion with GitLab Duo context exclusions', :api, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :repository, maintainers: [user]) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let_it_be(:oauth_token) { create(:oauth_access_token, user: user, scopes: [:mcp]) }

  let_it_be(:position, freeze: false) do
    Gitlab::Diff::Position.new(
      old_path: 'files/ruby/popen.rb',
      new_path: 'files/ruby/popen.rb',
      old_line: nil,
      new_line: 9,
      diff_refs: merge_request.diff_refs
    )
  end

  let_it_be(:diff_note) do
    create(:diff_note_on_merge_request, noteable: merge_request, position: position, project: project)
  end

  let_it_be(:suggestion) do
    create(:suggestion,
      note: diff_note,
      from_content: "      raise RuntimeError, \"System commands must be given as an array of strings\"\n",
      to_content: "      raise RuntimeError, 'Explosion'\n      # explosion?")
  end

  let(:auth) { { oauth_access_token: oauth_token } }
  let(:caller) { user }

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: true, mcp_server_enabled: true)
    project.project_setting.update!(duo_context_exclusion_settings: { 'exclusion_rules' => exclusion_rules })
  end

  def source_branch_sha
    project.repository.commit(merge_request.source_branch).sha
  end

  def apply_suggestion
    post api('/mcp', caller, **auth), params: {
      jsonrpc: '2.0', method: 'tools/call', id: '1',
      params: { name: 'apply_suggestion', arguments: { id: suggestion.id } }
    }, as: :json

    expect(response).to have_gitlab_http_status(:ok)
    json_response.fetch('result')
  end

  shared_examples 'refuses the excluded file' do
    it 'refuses to apply it and returns none of the file content', :aggregate_failures do
      sha_before = source_branch_sha

      result = apply_suggestion

      expect(result['isError']).to be(true)
      expect(result.to_json).to include("File 'files/ruby/popen.rb' is excluded from AI context")
      expect(result.to_json).not_to include('System commands must be given')
      expect(suggestion.reload).not_to be_applied
      expect(source_branch_sha).to eq(sha_before)
    end
  end

  context 'when the suggestion is on a file excluded from GitLab Duo context' do
    let(:exclusion_rules) { ['files/ruby/*.rb'] }

    it_behaves_like 'refuses the excluded file'

    context 'with a fine-grained personal access token' do
      let(:pat) do
        create(:granular_pat,
          user: user,
          boundary: ::Authz::Boundary.for(:user),
          permissions: :execute_mcp_tool,
          additional_scopes: [{ boundary: ::Authz::Boundary.for(project), permissions: %i[apply_suggestion] }])
      end

      let(:auth) { { personal_access_token: pat } }
      let(:caller) { nil }

      it_behaves_like 'refuses the excluded file'
    end

    context 'when the user cannot access the project' do
      let_it_be(:outsider) { create(:user) }
      let_it_be(:outsider_token) { create(:oauth_access_token, user: outsider, scopes: [:mcp]) }

      let(:auth) { { oauth_access_token: outsider_token } }
      let(:caller) { outsider }

      it 'returns the permission error without naming the file', :aggregate_failures do
        result = apply_suggestion

        expect(result['isError']).to be(true)
        expect(result.to_json).to include('403 Forbidden')
        expect(result.to_json).not_to include('popen.rb')
        expect(suggestion.reload).not_to be_applied
      end
    end
  end

  context 'when the suggestion is on a file that is not excluded' do
    let(:exclusion_rules) { ['*.md'] }

    it 'applies it', :aggregate_failures do
      sha_before = source_branch_sha

      result = apply_suggestion

      expect(result['isError']).to be(false)
      expect(suggestion.reload).to be_applied
      expect(source_branch_sha).not_to eq(sha_before)
    end
  end
end
