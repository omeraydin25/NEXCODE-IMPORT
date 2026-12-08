# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Projects, :aggregate_failures, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :repository, create_branch: 'something_else', namespace: user.namespace, updated_at: 5.days.ago) }

  describe 'PUT /projects/:id/transfer', :clean_gitlab_redis_rate_limiting do
    let(:path) { "/projects/#{project.id}/transfer" }

    it_behaves_like 'rate limited endpoint', rate_limit_key: :project_transfer do
      let_it_be(:user2) { create(:user) }
      let_it_be(:project2) { create(:project, namespace: user2.namespace) }

      let(:current_user) { user }

      def request
        put api(path, user), params: { namespace: user.namespace.id }
      end

      def request_with_second_scope
        put api("/projects/#{project2.id}/transfer", user2), params: { namespace: user2.namespace.id }
      end
    end

    context 'when the namespace_transfer_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(namespace_transfer_rate_limit: false)
      end

      it 'counts the request in log mode' do
        rate_limit_state = []
        allow(Gitlab::Instrumentation::RateLimitState)
          .to receive(:track).and_wrap_original do |original, *args|
          original.call(*args)
          rate_limit_state = Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, [])
        end

        put api(path, user), params: { namespace: user.namespace.id }

        expect(rate_limit_state)
          .to include('applimiter_project_transfer:limit_project_transfers_by_user_log:allow')
      end
    end

    context 'when authenticated as owner' do
      let(:group) { create :group }

      it 'schedules async transfer and returns ok status' do
        group.add_owner(user)

        put api(path, user), params: { namespace: group.id }

        expect(response).to have_gitlab_http_status(:ok)
        expect(project.project_namespace.reload.state).to eq('transfer_scheduled')
      end

      it 'fails when transferring to a non owned namespace' do
        put api(path, user), params: { namespace: group.id }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'fails when transferring to an unknown namespace' do
        put api(path, user), params: { namespace: 'unknown' }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'fails on missing namespace' do
        put api(path, user)

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      context 'when the project is archived' do
        before do
          project.update!(archived: true)
          group.add_owner(user)
        end

        it 'returns forbidden' do
          put api(path, user), params: { namespace: group.id }

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when transfer cannot be scheduled' do
        before do
          group.add_owner(user)
          project.project_namespace.schedule_transfer!(transition_user: user)
          Gitlab::ExclusiveLease.new(
            Projects::TransferWorker.lease_key(project.id), timeout: 30.minutes
          ).try_obtain
        end

        it 'returns error when already scheduled', :aggregate_failures do
          put api(path, user), params: { namespace: group.id }

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['message'])
            .to eq('Unable to initiate transfer. The project may already have a transfer in progress.')
        end
      end
    end

    it_behaves_like 'authorizing granular token permissions', :transfer_project do
      let(:group) { build(:group) }
      let(:boundary_object) { project }
      let(:request) do
        put api("/projects/#{project.id}/transfer", personal_access_token: pat),
          params: { namespace: group.id }
      end

      before do
        group.add_owner(user)
      end
    end
  end

  describe 'GET /projects/:id/transfer_locations' do
    let_it_be(:user) { create(:user) }
    let_it_be(:source_group) { create(:group) }
    let_it_be(:project) { create(:project, group: source_group) }

    let(:params) { {} }

    subject(:request) do
      get api("/projects/#{project.id}/transfer_locations", user), params: params
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :transfer_locations_api do
      let(:current_user) { user }

      def request
        get api("/projects/#{project.id}/transfer_locations", user)
      end

      def request_with_second_scope
        get api("/projects/#{project.id}/transfer_locations", create(:user))
      end
    end

    context 'when the group_hierarchy_read_rate_limit feature flag is disabled' do
      before do
        stub_feature_flags(group_hierarchy_read_rate_limit: false)
      end

      it 'does not check the rate limit' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original

        get api("/projects/#{project.id}/transfer_locations", user)

        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled_request?)
          .with(anything, anything, :transfer_locations_api, anything)
        expect(response).not_to have_gitlab_http_status(:too_many_requests)
      end
    end

    context 'when the user has rights to transfer the project' do
      let_it_be(:guest_group) { create(:group) }
      let_it_be(:maintainer_group) { create(:group, name: 'maintainer group', path: 'maintainer-group') }
      let_it_be(:owner_group) { create(:group, name: 'owner group', path: 'owner-group') }

      before do
        source_group.add_owner(user)
        guest_group.add_guest(user)
        maintainer_group.add_maintainer(user)
        owner_group.add_owner(user)
      end

      it_behaves_like 'authorizing granular token permissions', :read_project_transfer_location do
        let(:boundary_object) { project }
        let(:request) do
          get api("/projects/#{project.id}/transfer_locations", personal_access_token: pat)
        end
      end

      it 'returns 200' do
        request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to include_pagination_headers
      end

      it 'includes groups where the user has permissions to transfer a project to' do
        request

        expect(project_ids_from_response).to match_array [maintainer_group.id, owner_group.id]
      end

      it 'does not include groups where the user doesn not have permissions to transfer a project' do
        request

        expect(project_ids_from_response).not_to include(guest_group.id)
      end

      it 'does not include the group id of the current project' do
        request

        expect(project_ids_from_response).not_to include(project.group.id)
      end

      context 'with search' do
        let(:params) { { search: 'maintainer' } }

        it 'includes groups where the user has permissions to transfer a project to' do
          request

          expect(project_ids_from_response).to contain_exactly(maintainer_group.id)
        end
      end

      context 'when the project is in a different organization than the current organization' do
        let_it_be(:other_organization) { create(:organization) }
        let_it_be(:source_group) { create(:group, organization: other_organization) }
        let_it_be(:project) { create(:project, group: source_group) }
        let_it_be(:owner_group_in_other_organization) { create(:group, organization: other_organization) }

        before do
          owner_group_in_other_organization.add_owner(user)
        end

        it 'only includes groups in the organization of the project' do
          request

          expect(project_ids_from_response).to contain_exactly(owner_group_in_other_organization.id)
        end
      end

      context 'group shares' do
        let_it_be(:shared_to_owner_group) { create(:group) }
        let_it_be(:shared_to_guest_group) { create(:group) }

        before do
          create(:group_group_link, :owner, shared_with_group: owner_group, shared_group: shared_to_owner_group)
          create(:group_group_link, :guest, shared_with_group: guest_group, shared_group: shared_to_guest_group)
        end

        it 'only includes groups arising from group shares where the user has permission to transfer a project to' do
          request

          expect(project_ids_from_response).to include(shared_to_owner_group.id)
          expect(project_ids_from_response).not_to include(shared_to_guest_group.id)
        end
      end

      def project_ids_from_response
        json_response.map { |project| project['id'] }
      end
    end

    context 'when the user does not have permissions to transfer the project' do
      before do
        source_group.add_developer(user)
      end

      it 'returns 403' do
        request

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end
  end
end
