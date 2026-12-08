# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Projects, :aggregate_failures, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be(:user2) { create(:user) }
  let_it_be(:admin) { create(:admin) }
  let_it_be_with_reload(:project) { create(:project, :repository, create_branch: 'something_else', namespace: user.namespace, updated_at: 5.days.ago) }

  describe 'POST /projects/:id/restore' do
    let_it_be(:group) { create(:group, owners: user) }
    let_it_be_with_reload(:project) { create(:project, group: group) }

    context 'when project is scheduled for deletion' do
      before do
        project.project_namespace.schedule_deletion!(transition_user: user)
      end

      it 'restores project' do
        post api("/projects/#{project.id}/restore", user)

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['marked_for_deletion_at']).to be_falsey
        expect(json_response['marked_for_deletion_on']).to be_falsey
      end

      it_behaves_like 'authorizing granular token permissions', :restore_project do
        let(:boundary_object) { project }

        let(:request) do
          post api("/projects/#{project.id}/restore", personal_access_token: pat)
        end
      end

      it_behaves_like 'rate limited endpoint', rate_limit_key: :namespace_restore do
        let(:current_user) { user }

        def request
          post api("/projects/#{project.id}/restore", user)
        end

        def request_with_second_scope
          post api("/projects/#{project.id}/restore", create(:user, owner_of: group))
        end
      end

      context 'when the namespace_update_rate_limit feature flag is disabled' do
        before do
          stub_feature_flags(namespace_update_rate_limit: false)
        end

        it 'does not check the rate limit' do
          allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

          post api("/projects/#{project.id}/restore", user)

          expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
            .with(anything, anything, :namespace_restore, anything)
        end
      end
    end

    it 'returns error if project is already being deleted' do
      message = 'Error'
      expect(::Projects::RestoreService).to receive_message_chain(:new, :execute).and_return({ status: :error, message: message })

      post api("/projects/#{project.id}/restore", user)

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response["message"]).to eq(message)
    end
  end

  describe 'DELETE /projects/:id' do
    let(:path) { "/projects/#{project.id}" }
    let(:admin_mode) { false }
    let(:params) { {} }

    subject(:api_request) { delete api(path, user, admin_mode: admin_mode), params: params }

    it_behaves_like 'DELETE request permissions for admin mode' do
      let(:success_status_code) { :accepted }
      let(:failed_status_code) { :not_found }
    end

    it_behaves_like 'authorizing granular token permissions', :delete_project do
      let(:boundary_object) { project }
      let(:request) do
        delete api("/projects/#{project.id}", personal_access_token: pat)
      end
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :project_delete_api do
      let(:current_user) { user }

      def request
        delete api(path, user)
      end

      def request_with_second_scope
        delete api(path, user2)
      end
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :project_permanent_delete_api do
      let(:current_user) { user }

      def request
        delete api(path, user), params: { permanently_remove: true }
      end

      def request_with_second_scope
        delete api(path, user2), params: { permanently_remove: true }
      end
    end

    context 'when the group_and_project_delete_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(group_and_project_delete_rate_limit: false)
      end

      it 'does not check the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

        api_request

        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
          .with(anything, anything, :project_delete_api, anything)
        expect(response).not_to have_gitlab_http_status(:too_many_requests)
      end
    end

    context 'when authenticated as user' do
      it 'removes project' do
        api_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['message']).to eql('202 Accepted')
      end

      it_behaves_like '412 response' do
        let(:success_status) { 202 }

        subject(:request) { api(path, user) }
      end

      it 'does not remove a project if not an owner' do
        user3 = create(:user)
        project.add_developer(user3)
        delete api(path, user3)
        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it 'does not remove a non existing project' do
        delete api("/projects/#{non_existing_record_id}", user)
        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'does not remove a project not attached to user' do
        delete api(path, user2)
        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when authenticated as admin' do
      it_behaves_like '412 response' do
        let(:success_status) { 202 }

        subject(:request) { api(path, admin, admin_mode: true) }
      end
    end

    shared_examples 'deletes project immediately' do
      it :aggregate_failures do
        expect(::Projects::DestroyService).to receive(:new).with(project, user, {}).and_call_original

        api_request

        expect(response).to have_gitlab_http_status(:accepted)
      end
    end

    shared_examples 'immediately delete project error' do
      let(:expected_http_status) { :bad_request }

      it :aggregate_failures do
        expect(::Projects::DestroyService).not_to receive(:new)
        expect(::Projects::MarkForDeletionService).not_to receive(:new)

        api_request

        expect(response).to have_gitlab_http_status(expected_http_status)
        expect(Gitlab::Json.parse(response.body)['message']).to eq(error_message)
      end
    end

    context 'for delayed deletion' do
      let_it_be(:group) { create(:group) }
      let_it_be_with_reload(:project) { create(:project, group: group, owners: user) }

      it 'marks the project for deletion' do
        expect(::Projects::MarkForDeletionService).to receive(:new).with(project, user, {}).and_call_original

        api_request

        expect(response).to have_gitlab_http_status(:accepted)
        expect(project.reload.self_deletion_scheduled?).to be_truthy
      end

      context 'when ancestor is already marked for deletion' do
        before do
          create(:group_deletion_schedule, group: group)
        end

        it 'do not mark project for delayed deletion but return success', :clean_gitlab_redis_queues do
          expect(::Projects::DestroyService).not_to receive(:new)
          expect(::Projects::MarkForDeletionService).not_to receive(:new)

          delete api(path, user), params: params

          expect(response).to have_gitlab_http_status(:accepted)
          expect(project.self_deletion_scheduled_deletion_created_on).to be_nil
          expect(project.deleting_user).to be_nil
        end
      end

      it 'returns error if project cannot be marked for deletion' do
        message = 'Error'
        expect(::Projects::MarkForDeletionService).to receive_message_chain(:new, :execute).and_return({ status: :error, message: message })

        api_request

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response["message"]).to eq(message)
      end

      context 'when permanently_remove param is true' do
        before do
          params.merge!(permanently_remove: true)
        end

        context 'when project is not marked for deletion' do
          let(:error_message) { 'Project must be marked for deletion first.' }

          it_behaves_like 'immediately delete project error'
        end

        context 'when project is already marked for deletion' do
          before do
            project.update!(archived: true, marked_for_deletion_at: 1.day.ago, deleting_user: user)
          end

          context 'with correct project full path' do
            before do
              params.merge!(full_path: project.full_path)
            end

            it_behaves_like 'deletes project immediately'
          end

          context 'with incorrect project full path' do
            let(:error_message) { '`full_path` is incorrect. You must enter the complete path for the project.' }

            before do
              params.merge!(full_path: "#{project.full_path}-wrong-path")
            end

            it_behaves_like 'immediately delete project error'
          end
        end
      end
    end
  end
end
