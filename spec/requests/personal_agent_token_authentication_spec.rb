# frozen_string_literal: true

require 'spec_helper'

# A personal agent's token runs as its owner, limited by the token.
RSpec.describe 'Personal agent token authentication', feature_category: :system_access do
  include GitHttpHelpers
  include GraphqlHelpers
  include LfsHttpHelpers
  include WorkhorseLfsHelpers

  let_it_be_with_reload(:owner) { create(:user, :with_namespace) }
  let_it_be_with_reload(:agent) { create(:user, :personal_agent, provisioned_by_user: owner) }
  let_it_be(:project) { create(:project, :repository, :private, developers: owner) }
  let_it_be(:reporter_project) { create(:project, :repository, :private, reporters: owner) }

  let(:token) { agent_token(project, :read_project) }
  let(:linked_identities) { [] }

  before do
    allow(::Gitlab::Auth::PersonalAgent).to receive(:link_from_personal_access_token!).and_wrap_original do |m, *args|
      m.call(*args).tap do
        identity = ::Gitlab::Auth::Identity.currently_linked
        linked_identities << [identity&.primary_user, identity&.scoped_user, identity&.link_context]
      end
    end
  end

  def agent_token(boundary_object, *permissions, user: agent)
    assignables = permissions.map do |permission|
      ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
    end

    create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object), permissions: assignables)
  end

  shared_examples 'linked as the owner' do
    it 'links the agent to its owner for authentication' do
      request

      expect(linked_identities.uniq).to eq([[agent, owner, :authentication]])
    end
  end

  describe 'REST API' do
    let(:request) { get api("/projects/#{project.id}", personal_access_token: token) }

    # The agent has no membership of its own, so this also shows that no second check runs as the agent.
    it "runs as the owner with the owner's access" do
      request

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['id']).to eq(project.id)
    end

    it_behaves_like 'linked as the owner'

    it 'reports the owner as the current user' do
      get api('/user', personal_access_token: agent_token(:user, :read_user))

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['username']).to eq(owner.username)
    end

    it 'allows only what the token allows' do
      post api("/projects/#{project.id}/issues", personal_access_token: token), params: { title: 'Not allowed' }

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(project.issues).to be_empty
    end

    it 'allows nothing the owner cannot do, whatever the token allows' do
      delete api("/projects/#{project.id}", personal_access_token: agent_token(project, :delete_project))

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(project.reload.pending_delete).to be(false)
    end

    it "can't see a project the owner can't see" do
      other_project = create(:project, :private)

      get api("/projects/#{other_project.id}", personal_access_token: agent_token(other_project, :read_project))

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it "tells the agent about a project outside the token's boundary that the owner can see" do
      get api("/projects/#{reporter_project.id}", personal_access_token: token)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  describe 'GraphQL API' do
    let(:query) { graphql_query_for(:project, { full_path: project.full_path }, 'id') }
    let(:request) { post_graphql(query, token: { personal_access_token: token }) }

    it "runs as the owner with the owner's access" do
      request

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:project, :id)).to eq(project.to_global_id.to_s)
    end

    it_behaves_like 'linked as the owner'

    it "can't see a project the owner can't see" do
      other_project = create(:project, :private)
      query = graphql_query_for(:project, { full_path: other_project.full_path }, 'id')

      post_graphql(query, token: { personal_access_token: agent_token(other_project, :read_project) })

      expect(graphql_data_at(:project)).to be_nil
    end
  end

  describe 'Git over HTTP' do
    let(:token) { agent_token(project, :download_code, :push_code) }
    let(:request) { clone_get("#{project.full_path}.git", user: agent.username, password: token.token) }

    it 'clones and pushes as the owner' do
      download("#{project.full_path}.git", user: agent.username, password: token.token) do |response|
        expect(response).to have_gitlab_http_status(:ok)
      end

      push_get("#{project.full_path}.git", user: agent.username, password: token.token)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['GL_ID']).to eq("user-#{owner.id}")
    end

    it_behaves_like 'linked as the owner'

    it "can't push where the owner can't" do
      token = agent_token(reporter_project, :download_code, :push_code)

      push_get("#{reporter_project.full_path}.git", user: agent.username, password: token.token)

      expect(response).to have_gitlab_http_status(:forbidden)
    end
  end

  describe 'Git LFS' do
    let_it_be(:lfs_object) { create(:lfs_object, :with_file) }

    let(:token) { agent_token(project, :download_code) }
    let(:headers) do
      { 'Authorization' => ActionController::HttpAuthentication::Basic.encode_credentials(agent.username, token.token) }
    end

    let(:request) do
      post_lfs_json(batch_url(project), download_body('oid' => lfs_object.oid, 'size' => lfs_object.size), headers)
    end

    before_all do
      project.lfs_objects << lfs_object
    end

    before do
      stub_lfs_setting(enabled: true)
    end

    it 'downloads as the owner' do
      request

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['objects'].first['actions']).to have_key('download')
    end

    it_behaves_like 'linked as the owner'
  end

  describe 'container registry login' do
    let(:token) { agent_token(project, :read_container_repository) }
    let(:headers) do
      { authorization: ActionController::HttpAuthentication::Basic.encode_credentials(agent.username, token.token) }
    end

    let(:request) do
      get '/jwt/auth',
        params: { service: 'container_registry', scope: "repository:#{project.full_path}:pull" },
        headers: headers
    end

    before do
      stub_container_registry_config(enabled: true, key: 'spec/fixtures/x509_certificate_pk.key')
    end

    def granted_actions
      payload, = JWT.decode(json_response['token'], nil, false)

      payload['access'].flat_map { |access| access['actions'] }
    end

    it "logs in as the owner with the owner's access" do
      request

      expect(response).to have_gitlab_http_status(:ok)
      expect(granted_actions).to eq(['pull'])
    end

    it_behaves_like 'linked as the owner'
  end

  describe "an admin's agent" do
    let_it_be(:owner) { create(:admin) }
    let_it_be(:agent) { create(:user, :personal_agent, provisioned_by_user: owner) }

    let_it_be(:other_project) { create(:project, :private) }

    shared_examples 'refused admin access' do
      it 'is refused an admin-only endpoint' do
        get api('/sidekiq/queue_metrics', personal_access_token: agent_token(:instance, :read_sidekiq_metric))

        expect(response).to have_gitlab_http_status(:forbidden)
      end

      it "can't see a project only an admin can see" do
        get api("/projects/#{other_project.id}", personal_access_token: agent_token(other_project, :read_project))

        expect(response).to have_gitlab_http_status(:not_found)
      end

      it 'is not given the container registry catalog' do
        stub_container_registry_config(enabled: true, key: 'spec/fixtures/x509_certificate_pk.key')
        token = agent_token(project, :read_container_repository)

        get '/jwt/auth',
          params: { service: 'container_registry', scope: 'registry:catalog:*' },
          headers: { authorization: ActionController::HttpAuthentication::Basic.encode_credentials(
            agent.username, token.token) }

        payload, = JWT.decode(json_response['token'], nil, false)
        expect(Array(payload['access'])).to be_empty
      end

      # Protected ref checks call admin? directly instead of going through a policy.
      it "can't push where only instance admins may push", :request_store do
        # let_it_be freezes project, and creating a protected branch touches it.
        branch_project = Project.find(project.id)
        protected_branch = create(:protected_branch, project: branch_project, name: 'admins-only')
        access_level = protected_branch.push_access_levels.first
        access_level.update!(access_level: ::Gitlab::Access::ADMIN)

        ::Gitlab::Auth::PersonalAgent.link_from_personal_access_token!(agent_token(project, :read_project))

        expect(access_level.check_access(owner, branch_project)).to be(false)
      end
    end

    it_behaves_like 'refused admin access'

    context 'when admin mode is enabled', :enable_admin_mode do
      it_behaves_like 'refused admin access'

      it 'lets the owner use an admin-only endpoint with their own token' do
        token = agent_token(:instance, :read_sidekiq_metric, user: owner)

        get api('/sidekiq/queue_metrics', personal_access_token: token)

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end

  describe 'refusals' do
    shared_examples 'refused on every surface' do
      it 'refuses REST' do
        get api("/projects/#{project.id}", personal_access_token: token)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'refuses GraphQL' do
        post_graphql(graphql_query_for(:project, { full_path: project.full_path }, 'id'),
          token: { personal_access_token: token })

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'refuses Git over HTTP' do
        clone_get("#{project.full_path}.git", user: agent.username, password: token.token)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      it 'refuses container registry login' do
        stub_container_registry_config(enabled: true, key: 'spec/fixtures/x509_certificate_pk.key')

        get '/jwt/auth',
          params: { service: 'container_registry', scope: "repository:#{project.full_path}:pull" },
          headers: { authorization: ActionController::HttpAuthentication::Basic.encode_credentials(
            agent.username, token.token) }

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    let(:token) { agent_token(project, :read_project, :download_code, :read_container_repository) }

    context 'when personal agents are disabled for the owner' do
      before do
        stub_feature_flags(personal_agents: create(:user))
      end

      it_behaves_like 'refused on every surface'
    end

    context 'when the agent is deactivated' do
      before do
        agent.deactivate!
      end

      it_behaves_like 'refused on every surface'
    end

    context 'when the agent is blocked' do
      before do
        agent.block!
      end

      it_behaves_like 'refused on every surface'
    end

    %i[block! deactivate! ban!].each do |transition|
      context "when the owner is #{transition.to_s.delete('!')}ed" do
        before do
          owner.public_send(transition)
        end

        it_behaves_like 'refused on every surface'
      end
    end

    context 'when the token is revoked' do
      before do
        token.revoke!
      end

      it_behaves_like 'refused on every surface'
    end

    context 'when the token is expired' do
      before do
        token.update_column(:expires_at, 1.day.ago)
      end

      it_behaves_like 'refused on every surface'
    end

    context 'when the token is a legacy token' do
      let(:token) { create(:personal_access_token, user: agent, scopes: %w[api read_repository]) }

      it_behaves_like 'refused on every surface'
    end

    describe 'logging the reason' do
      before do
        owner.block!
        allow(Gitlab::ApplicationContext).to receive(:push).and_call_original
      end

      def expect_logged_reason(**attributes)
        expect(Gitlab::ApplicationContext).to have_received(:push)
          .with(hash_including(auth_fail: have_attributes(reason: 'personal_agent_owner_inactive',
            token_id: "PersonalAccessToken/#{token.id}", **attributes))).at_least(:once)
      end

      it 'logs why REST refused the token' do
        get api("/projects/#{project.id}", personal_access_token: token)

        expect_logged_reason
      end

      it 'logs why Git over HTTP refused the token' do
        clone_get("#{project.full_path}.git", user: agent.username, password: token.token)

        # Same header type the API reports for basic auth.
        expect_logged_reason(auth_header_type: 'other')
      end
    end
  end
end
