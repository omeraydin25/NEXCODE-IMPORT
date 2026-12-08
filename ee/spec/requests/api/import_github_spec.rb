# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::ImportGithub, feature_category: :importers do
  include ExclusiveLeaseHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, owners: user) }

  let(:token) { 'ghp_asdasd12345' }
  let(:client) { instance_double(Gitlab::GithubImport::Client) }
  let(:import_service) do
    instance_double(
      Import::GithubService,
      execute: { status: :error, http_status: :unprocessable_entity, message: 'stop' },
      :request_channel= => nil,
      :credential_type= => nil
    )
  end

  let(:request_params) do
    {
      target_namespace: group.full_path,
      personal_access_token: token,
      repo_id: 1,
      optional_stages: { continuous_sync: true }
    }
  end

  before do
    allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_return(false)
    allow(Gitlab::GithubImport::Client).to receive(:new).and_return(client)
    allow(Import::GithubService).to receive(:new).and_return(import_service)
  end

  describe 'POST /import/github with continuous_sync' do
    it 'keeps the stage and sets the personal access token credential type' do
      expect(Import::GithubService).to receive(:new).with(
        client, user, a_hash_including('optional_stages' => { 'continuous_sync' => 'true' })
      ).and_return(import_service)
      expect(import_service).to receive(:credential_type=).with(:personal_access_token)

      post api('/import/github', user), params: request_params
    end

    it 'sets the personal access token credential type when continuous sync is not requested' do
      expect(import_service).to receive(:credential_type=).with(:personal_access_token)

      post api('/import/github', user), params: request_params.merge(optional_stages: { attachments_import: true })
    end

    it 'does not check the host when continuous_sync is false' do
      post api('/import/github', user), params: request_params.merge(
        github_hostname: 'https://github.example.com', optional_stages: { continuous_sync: false }
      )

      expect(json_response['errors']).to eq('stop')
    end

    context 'with the GitHub host' do
      it 'builds the client for the default host' do
        expect(Gitlab::GithubImport::Client).to receive(:new).with(token, host: nil, per_page: nil).and_return(client)

        post api('/import/github', user), params: request_params.merge(github_hostname: 'https://API.github.com')
      end

      where(:hostname) do
        ['github.com', 'GitHub.com', 'api.github.com', 'https://github.com', 'https://api.github.com/']
      end

      with_them do
        it 'is accepted' do
          expect(import_service).to receive(:execute)
            .and_return({ status: :error, http_status: :unprocessable_entity, message: 'stop' })

          post api('/import/github', user), params: request_params.merge(github_hostname: hostname)

          expect(json_response['errors']).to eq('stop')
        end
      end

      it 'is accepted when blank' do
        post api('/import/github', user), params: request_params.merge(github_hostname: '')

        expect(json_response['errors']).to eq('stop')
      end
    end

    context 'with another host' do
      where(:hostname) do
        [
          'https://github.example.com',
          'http://github.com',
          'https://github.com:8443',
          'https://user@github.com',
          'https://github.com/api/v3',
          'https://github.com.evil.example',
          'https://github.com?x=1',
          'ghe.example.com',
          'https://'
        ]
      end

      with_them do
        it 'returns 422 before building the client or the service' do
          expect(Gitlab::GithubImport::Client).not_to receive(:new)
          expect(Import::GithubService).not_to receive(:new)

          post api('/import/github', user), params: request_params.merge(github_hostname: hostname)

          expect(response).to have_gitlab_http_status(:unprocessable_entity)
          expect(json_response['message']).to eq('Continuous sync is only available for github.com.')
        end
      end

      it 'is not checked when continuous sync is not requested' do
        post api('/import/github', user),
          params: request_params.merge(github_hostname: 'https://github.example.com', optional_stages: {})

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(json_response['errors']).to eq('stop')
      end
    end
  end

  # The gists route doesn't declare optional_stages, so a request can send it as any type.
  describe 'POST /import/github/gists' do
    let(:gists_service) { instance_double(Import::Github::GistsImportService, execute: { status: :success }) }

    before do
      allow(Import::Github::GistsImportService).to receive(:new).and_return(gists_service)
    end

    it 'does not fail when optional_stages is a string' do
      post api('/import/github/gists', user), params: { personal_access_token: token, optional_stages: 'foo' }

      expect(response).to have_gitlab_http_status(:accepted)
    end

    it 'does not fail when optional_stages is an array' do
      post api('/import/github/gists', user), params: { personal_access_token: token, optional_stages: ['x'] }

      expect(response).to have_gitlab_http_status(:accepted)
    end
  end

  describe 'POST /projects/:id/import/github/sync/restore' do
    # Reloaded for each example, so the import data built in `before` is not a stale association after a rollback.
    let_it_be(:project, reload: true) do
      create(:project, :import_started, import_type: 'github', maintainers: user)
    end

    let(:old_token) { 'ghp_old_token' }
    let(:new_token) { 'ghp_new_token' }
    let(:url) { "/projects/#{project.id}/import/github/sync/restore" }
    let(:params) { { personal_access_token: new_token } }
    let(:github_repository) { { id: repository.provider_repository_xid } }
    let(:github_account) { { id: 987_654, login: 'new-github-user' } }
    let(:github_client) do
      instance_double(Gitlab::GithubImport::Client, parallel?: true, repository: github_repository,
        octokit: instance_double(Octokit::Client, user: github_account), create_hook: { id: 42 })
    end

    let_it_be(:repository, reload: true) do
      create(:import_sync_repository, :personal_access_token, :token_revoked, project: project)
    end

    def stored_token
      project.reload.import_data.credentials[:user]
    end

    before do
      project.import_data ||= project.build_import_data
      project.import_data.merge_credentials(user: old_token)
      project.import_data.save!

      allow(Gitlab::GithubImport).to receive(:new_client_for)
        .with(project, token: new_token, parallel: true).and_return(github_client)
      allow(github_client).to receive(:with_rate_limit).and_yield
      allow(Import::Sync::Repositories::ReconcileWorker).to receive(:perform_async)
    end

    it 'replaces the token, restores GitHub updates and returns their status' do
      post api(url, user), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to include('state' => 'provider_canonical', 'read_only' => true)
      expect(json_response).not_to have_key('warning')
      expect(stored_token).to eq(new_token)
      expect(repository.reload).to be_provider_canonical
      expect(repository.provider_webhook_xid).to eq(42)
      expect(repository).to have_attributes(
        provider_account_xid: github_account[:id], provider_account_login: github_account[:login]
      )
    end

    it 'audits the restore with the user who requested it' do
      expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
        hash_including(name: 'github_updates_restored', author: user, scope: project, target: project)
      ).and_call_original

      post api(url, user), params: params

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'does not return the token' do
      post api(url, user), params: params

      expect(response.body).not_to include(new_token)
    end

    it 'does not check the continuous sync feature flag' do
      stub_feature_flags(github_continuous_import: false)

      post api(url, user), params: params

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'shares the project import rate limit' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(:project_import, scope: { user: user, action: :project_import }).and_return(true)

      post api(url, user), params: params

      expect(response).to have_gitlab_http_status(:too_many_requests)
      expect(stored_token).to eq(old_token)
    end

    it_behaves_like 'authorizing granular token permissions', :restore_github_update do
      let(:boundary_object) { project }
      let(:request) { post api(url, personal_access_token: pat), params: params }
    end

    context 'when GitHub does not allow creating the webhook' do
      before do
        allow(github_client).to receive(:create_hook).and_raise(Octokit::Forbidden)
      end

      it 'restores GitHub updates and returns a warning' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['state']).to eq('provider_canonical')
        expect(json_response['warning']).to include('GitHub did not allow creating a webhook')
        expect(stored_token).to eq(new_token)
      end

      it 'does not return or log the token' do
        logged = []
        allow(Gitlab::GithubImport::Logger).to receive(:warn) { |payload| logged << payload }

        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(logged).not_to be_empty
        expect(logged.to_s).not_to include(new_token)
        expect(response.body).not_to include(new_token)
      end
    end

    context 'when GitHub rejects the token' do
      before do
        allow(github_client).to receive(:repository).and_raise(Octokit::Unauthorized)
      end

      it 'returns unauthorized and keeps the stored token' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:unauthorized)
        expect(json_response['error']).to eq('Wrong credentials')
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the token cannot read the repository' do
      before do
        allow(github_client).to receive(:repository).and_raise(Octokit::NotFound)
      end

      it 'returns unprocessable entity and keeps the stored token' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(json_response['message']).to include('cannot read the GitHub repository')
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the token reads a different repository' do
      let(:github_repository) { { id: repository.provider_repository_xid + 1 } }

      it 'returns unprocessable entity and keeps the stored token' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when GitHub is not available while reading the repository' do
      before do
        allow(github_client).to receive(:repository).and_raise(Octokit::BadGateway)
      end

      it 'returns service unavailable and keeps the stored token' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the connection to GitHub fails while reading the repository' do
      before do
        allow(github_client).to receive(:repository).and_raise(Faraday::ConnectionFailed.new('connection refused'))
      end

      it 'returns service unavailable and keeps the stored token' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the request to GitHub times out while creating the webhook' do
      before do
        allow(github_client).to receive(:create_hook).and_raise(Faraday::TimeoutError)
      end

      it 'returns service unavailable and rolls back' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub is not available while creating the webhook' do
      before do
        allow(github_client).to receive(:create_hook).and_raise(Octokit::BadGateway)
      end

      it 'returns service unavailable and rolls back' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub rate limits the request' do
      before do
        allow(github_client).to receive(:repository).and_raise(Gitlab::GithubImport::RateLimitError)
      end

      it 'returns too many requests' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when GitHub rate limits the account read' do
      before do
        allow(github_client).to receive(:with_rate_limit).and_raise(Gitlab::GithubImport::RateLimitError)
      end

      it 'returns too many requests and keeps the stored token' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when another change holds the webhook lease' do
      before do
        stub_exclusive_lease_taken("import_sync:repository:#{repository.id}:webhook")
      end

      it 'returns conflict and rolls back' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:conflict)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub updates are not disconnected' do
      before do
        repository.update!(authority_state: :provider_canonical, disconnect_reason: nil, restore_authority_state: nil)
      end

      it 'returns conflict' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:conflict)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the project was imported with OAuth' do
      before do
        repository.update!(credential_type: :oauth)
      end

      it 'returns unprocessable entity' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:unprocessable_entity)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the project has no GitHub updates' do
      let(:github_repository) { { id: 1 } }

      before do
        repository.destroy!
      end

      it 'returns not found' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the personal access token param is missing' do
      it 'returns bad request' do
        post api(url, user), params: {}

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when the personal access token param is blank' do
      it 'returns bad request' do
        post api(url, user), params: { personal_access_token: '' }

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end

    context 'when the user is a developer' do
      let_it_be(:developer) { create(:user, developer_of: project) }

      it 'returns forbidden' do
        post api(url, developer), params: params

        expect(response).to have_gitlab_http_status(:forbidden)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the user cannot see the project' do
      it 'returns not found' do
        post api(url, create(:user)), params: params

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when the project is archived' do
      before do
        project.update!(archived: true)
      end

      it 'returns forbidden' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:forbidden)
      end
    end

    context 'when the project is pending deletion' do
      before do
        project.update!(marked_for_deletion_at: Time.current, pending_delete: true)
      end

      it 'returns not found, as the project is hidden from the API' do
        post api(url, user), params: params

        expect(response).to have_gitlab_http_status(:not_found)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the user is not authenticated' do
      it 'returns unauthorized' do
        post api(url), params: params

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end
  end
end
