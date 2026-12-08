# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Releases, :aggregate_failures, feature_category: :release_orchestration do
  let_it_be_with_reload(:project) { create(:project, :repository, :private) }
  let_it_be(:maintainer) { create(:user) }

  before do
    project.add_maintainer(maintainer)
  end

  context 'when authenticated with a token that has the ai_workflows scope' do
    let_it_be(:oauth_token) { create(:oauth_access_token, user: maintainer, scopes: [:ai_workflows]) }
    let_it_be(:release) { create(:release, project: project, tag: 'v0.1', author: maintainer) }

    it 'returns the project releases' do
      get api("/projects/#{project.id}/releases", oauth_access_token: oauth_token)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to be_an(Array)
    end

    it 'returns a single release by tag' do
      get api("/projects/#{project.id}/releases/v0.1", oauth_access_token: oauth_token)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['tag_name']).to eq('v0.1')
    end

    it 'allows HEAD requests' do
      head api("/projects/#{project.id}/releases", oauth_access_token: oauth_token)

      expect(response).to have_gitlab_http_status(:ok)
    end

    context 'with group releases' do
      let_it_be(:group) { create(:group) }
      let_it_be(:group_project, freeze: false) { create(:project, :repository, namespace: group) }
      let!(:group_release) { create(:release, project: group_project, tag: 'v0.2', author: maintainer) }

      before_all do
        group.add_maintainer(maintainer)
      end

      it 'returns the group releases' do
        get api("/groups/#{group.id}/releases", oauth_access_token: oauth_token)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to be_an(Array)
      end
    end

    it 'does not allow creating a release' do
      post api("/projects/#{project.id}/releases", oauth_access_token: oauth_token),
        params: { tag_name: 'v1.0', description: 'test' }

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'does not allow updating a release' do
      put api("/projects/#{project.id}/releases/v0.1", oauth_access_token: oauth_token),
        params: { description: 'updated' }

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'does not allow deleting a release' do
      delete api("/projects/#{project.id}/releases/v0.1", oauth_access_token: oauth_token)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end
end
