# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Projects, :aggregate_failures, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be(:user2) { create(:user) }
  let_it_be_with_refind(:user3) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :repository, create_branch: 'something_else', namespace: user.namespace, updated_at: 5.days.ago) }
  let_it_be_with_reload(:project3) do
    create(
      :project,
      :private,
      :repository,
      creator_id: user.id,
      namespace: user.namespace,
      merge_requests_enabled: false,
      issues_enabled: false, wiki_enabled: false,
      builds_enabled: false,
      snippets_enabled: false
    )
  end

  shared_examples 'a project star rate limit' do
    it_behaves_like 'rate limited endpoint', rate_limit_key: :project_star do
      let(:current_user) { user }

      def request
        post api(path, user)
      end

      def request_with_second_scope
        post api(path, create(:user, developer_of: project))
      end
    end

    it 'does not count requests for a project the user cannot see' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

      post api(path.sub(project.id.to_s, project3.id.to_s), user2)

      expect(response).to have_gitlab_http_status(:not_found)
      expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
        .with(anything, anything, :project_star, anything)
    end

    context 'when the project_star_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(project_star_rate_limit: false)
      end

      it 'counts the request in log mode', :clean_gitlab_redis_rate_limiting do
        rate_limit_state = []
        allow(Gitlab::Instrumentation::RateLimitState)
          .to receive(:track).and_wrap_original do |original, *args|
          original.call(*args)
          rate_limit_state = Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, [])
        end

        post api(path, user)

        expect(response).not_to have_gitlab_http_status(:too_many_requests)
        expect(rate_limit_state).to include('applimiter_project_star:limit_project_stars_by_user_log:allow')
      end
    end
  end

  describe 'POST /projects/:id/star' do
    let(:path) { "/projects/#{project.id}/star" }

    it_behaves_like 'a project star rate limit'

    context 'on an unstarred project' do
      it 'stars the project' do
        expect { post api(path, user) }.to change { project.reload.star_count }.by(1)

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['star_count']).to eq(1)
      end

      it_behaves_like 'authorizing granular token permissions', :star_project do
        let(:boundary_object) { project }
        let(:request) do
          post api("/projects/#{project.id}/star", personal_access_token: pat)
        end
      end
    end

    context 'on a starred project' do
      before do
        user.toggle_star(project)
        project.reload
      end

      it 'does not modify the star count' do
        expect { post api(path, user) }.not_to change { project.reload.star_count }

        expect(response).to have_gitlab_http_status(:not_modified)
      end
    end
  end

  describe 'POST /projects/:id/unstar' do
    let(:path) { "/projects/#{project.id}/unstar" }

    it_behaves_like 'a project star rate limit'

    context 'on a starred project' do
      before do
        user.toggle_star(project)
        project.reload
      end

      it 'unstars the project' do
        expect { post api(path, user) }.to change { project.reload.star_count }.by(-1)

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['star_count']).to eq(0)
      end

      it_behaves_like 'authorizing granular token permissions', :unstar_project do
        let(:boundary_object) { project }
        let(:request) do
          post api("/projects/#{project.id}/unstar", personal_access_token: pat)
        end
      end
    end

    context 'on an unstarred project' do
      it 'does not modify the star count' do
        expect { post api(path, user) }.not_to change { project.reload.star_count }

        expect(response).to have_gitlab_http_status(:not_modified)
      end
    end
  end

  describe 'GET /projects/:id/starrers' do
    let(:path) { "/projects/#{public_project.id}/starrers" }
    let_it_be(:public_project) { create(:project, :public) }
    let_it_be(:private_user) { create(:user, private_profile: true) }

    it_behaves_like 'rate limited endpoint', rate_limit_key: :namespace_relations_api do
      let(:current_user) { user }

      def request
        get api(path, user)
      end

      def request_with_second_scope
        get api(path, user2)
      end
    end

    context 'when the group_hierarchy_read_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(group_hierarchy_read_rate_limit: false)
      end

      it 'does not check the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

        get api(path, user)

        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
          .with(anything, anything, :namespace_relations_api, anything)
        expect(response).not_to have_gitlab_http_status(:too_many_requests)
      end
    end

    shared_examples_for 'project starrers response' do
      it 'returns an array of starrers' do
        get api(path, current_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to include_pagination_headers
        expect(json_response).to be_an Array
        expect(json_response[0]['starred_since']).to be_present
        expect(json_response[0]['user']).to be_present
      end

      it 'returns the proper security headers' do
        get api(path, current_user)

        expect(response).to include_security_headers
      end
    end

    before_all do
      user.users_star_projects.create!(project_id: public_project.id)
      private_user.users_star_projects.create!(project_id: public_project.id)
    end

    it_behaves_like 'authorizing granular token permissions', :read_starring_user do
      let(:boundary_object) { public_project }
      let(:request) do
        get api("/projects/#{public_project.id}/starrers", personal_access_token: pat)
      end

      before_all do
        public_project.add_developer(user)
      end
    end

    it 'returns not_found(404) for not existing project' do
      get api("/projects/#{non_existing_record_id}/starrers", user)

      expect(response).to have_gitlab_http_status(:not_found)
    end

    context 'public project without user' do
      it_behaves_like 'project starrers response' do
        let(:current_user) { nil }
      end

      it 'returns only starrers with a public profile' do
        get api(path, nil)

        user_ids = json_response.map { |s| s['user']['id'] }
        expect(user_ids).to include(user.id)
        expect(user_ids).not_to include(private_user.id)
      end
    end

    context 'public project with user with private profile' do
      it_behaves_like 'project starrers response' do
        let(:current_user) { private_user }
      end

      it 'returns current user with a private profile' do
        get api(path, private_user)

        user_ids = json_response.map { |s| s['user']['id'] }
        expect(user_ids).to include(user.id, private_user.id)
      end
    end

    context 'private project' do
      context 'with unauthorized user' do
        it 'returns not_found for existing but unauthorized project' do
          get api("/projects/#{project3.id}/starrers", user3)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'without user' do
        it 'returns not_found for existing but unauthorized project' do
          get api("/projects/#{project3.id}/starrers", nil)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end
  end
end
