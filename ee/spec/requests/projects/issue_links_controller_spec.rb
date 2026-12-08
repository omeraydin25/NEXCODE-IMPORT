# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::IssueLinksController, feature_category: :team_planning do
  let_it_be(:namespace) { create(:group, :public) }
  let_it_be(:project)   { create(:project, :public, namespace: namespace) }
  let_it_be(:user) { create(:user) }
  let_it_be(:issue1) { create(:issue, project: project) }
  let_it_be(:issue2) { create(:issue, project: project) }

  before_all do
    project.add_developer(user)
  end

  before do
    sign_in(user)
  end

  describe 'GET /*namespace_id/:project_id/issues/:issue_id/links' do
    let_it_be(:issue_link) { create(:issue_link, source: issue1, target: issue2, link_type: 'blocks') }

    it 'returns success response' do
      get namespace_project_issue_links_path(namespace, project, issue1, format: :json)

      expect(response).to have_gitlab_http_status(:ok)

      link = json_response.first
      expect(link['id']).to eq(issue2.id)
      expect(link['link_type']).to eq('blocks')
    end
  end

  describe 'POST /*namespace_id/:project_id/issues/:issue_id/links' do
    let(:params) { { issuable_references: [issue2.to_reference], link_type: 'is_blocked_by' } }

    subject(:create_link) do
      post namespace_project_issue_links_path(namespace, project, issue1), params: params, as: :json
    end

    it 'returns success response' do
      create_link

      expect(response).to have_gitlab_http_status(:ok)

      link = json_response['issuables'].first
      expect(link['id']).to eq(issue2.id)
      expect(link['link_type']).to eq('is_blocked_by')
    end

    context 'when blocked issues is disabled' do
      before do
        stub_licensed_features(blocked_issues: false)
      end

      it 'returns failure response' do
        create_link

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(json_response['message']).to eq('Blocked issues not available for current license')
      end
    end
  end
end
