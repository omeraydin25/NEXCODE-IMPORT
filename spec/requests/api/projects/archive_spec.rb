# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Projects, :aggregate_failures, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be_with_refind(:user3) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :repository, create_branch: 'something_else', namespace: user.namespace, updated_at: 5.days.ago) }

  describe 'POST /projects/:id/archive' do
    let(:path) { "/projects/#{project.id}/archive" }

    it_behaves_like 'rate limited endpoint', rate_limit_key: :project_archive do
      let(:current_user) { user }

      def request
        post api(path, user)
      end

      def request_with_second_scope
        post api(path, create(:user, owner_of: project))
      end
    end

    context 'when the namespace_update_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(namespace_update_rate_limit: false)
      end

      it 'does not check the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

        post api(path, user)

        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
          .with(anything, anything, :project_archive, anything)
      end
    end

    context 'on an unarchived project' do
      it 'archives the project' do
        post api(path, user)

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['archived']).to be_truthy
      end

      it_behaves_like 'authorizing granular token permissions', :archive_project do
        let(:boundary_object) { project }
        let(:request) do
          post api("/projects/#{project.id}/archive", personal_access_token: pat)
        end
      end
    end

    context 'on an archived project' do
      before do
        project.update!(archived: true)
      end

      it 'remains archived' do
        post api(path, user)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('Project is already archived.')
      end
    end

    context 'user without archiving rights to the project' do
      before do
        project.add_developer(user3)
      end

      it 'rejects the action' do
        post api(path, user3)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when a project is moved' do
      let_it_be(:redirect_route) { 'new/project/location' }
      let_it_be(:path) { "/projects/#{CGI.escape(redirect_route)}/archive" }

      before do
        project.route.create_redirect(redirect_route)
      end

      it 'returns 405 error' do
        post api(path, user)

        expect(response).to have_gitlab_http_status(:method_not_allowed)
      end

      context 'when user do not have access to the project' do
        it 'returns 404 error' do
          post api(path, create(:user))

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'when archive service returns an error' do
      it 'returns the error message' do
        allow_next_instance_of(::Projects::ArchiveService) do |instance|
          allow(instance).to receive(:execute).and_return(Projects::ArchiveService::ArchivingFailedError)
        end

        post api(path, user)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('Failed to archive project.')
      end
    end
  end

  describe 'POST /projects/:id/unarchive' do
    let(:path) { "/projects/#{project.id}/unarchive" }

    it_behaves_like 'rate limited endpoint', rate_limit_key: :project_archive do
      let(:current_user) { user }

      def request
        post api(path, user)
      end

      def request_with_second_scope
        post api(path, create(:user, owner_of: project))
      end
    end

    context 'when the namespace_update_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(namespace_update_rate_limit: false)
      end

      it 'does not check the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

        post api(path, user)

        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
          .with(anything, anything, :project_archive, anything)
      end
    end

    context 'on an unarchived project' do
      it 'returns error message' do
        post api(path, user)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('Failed to unarchive project.')
      end

      context 'when remove_project_ancestor_inherited_transitions flag is disabled' do
        before do
          stub_feature_flags(remove_project_ancestor_inherited_transitions: false)
        end

        it 'remains unarchived' do
          post api(path, user)

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['archived']).to be_falsey
        end
      end
    end

    context 'on an archived project' do
      before do
        project.project_namespace.archive!
      end

      it_behaves_like 'authorizing granular token permissions', :unarchive_project do
        let(:boundary_object) { project }
        let(:request) do
          post api("/projects/#{project.id}/unarchive", personal_access_token: pat)
        end
      end

      it 'unarchives the project' do
        post api(path, user)

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['archived']).to be_falsey
      end
    end

    context 'user without archiving rights to the project' do
      before do
        project.add_developer(user3)
      end

      it 'rejects the action' do
        post api(path, user3)

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when unarchive service returns an error' do
      it 'returns the error message' do
        allow_next_instance_of(::Projects::UnarchiveService) do |instance|
          allow(instance).to receive(:execute).and_return(Projects::UnarchiveService::UnarchivingFailedError)
        end

        post api(path, user)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to eq('Failed to unarchive project.')
      end
    end
  end
end
