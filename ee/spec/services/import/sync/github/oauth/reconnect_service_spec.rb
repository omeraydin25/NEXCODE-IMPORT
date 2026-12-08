# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Github::Oauth::ReconnectService, :aggregate_failures, feature_category: :importers do
  let_it_be_with_reload(:project) do
    create(
      :project,
      import_type: 'github',
      import_url: 'https://github.com/octo-org/example.git',
      import_data_attributes: {
        credentials: { user: 'revoked-token', refresh_token: 'revoked-refresh-token', expires_at: 1_700_000_000 }
      }
    )
  end

  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be_with_reload(:repository) do
    create(:import_sync_repository, :oauth, :token_revoked, project: project, application_generation: 3)
  end

  let(:user) { maintainer }
  let(:refresh_token) { 'new-refresh-token' }
  let(:expires_at) { 1_900_000_000 }
  let(:token) do
    instance_double(
      OAuth2::AccessToken,
      token: 'new-access-token',
      refresh_token: refresh_token,
      expires_at: expires_at,
      params: {}
    )
  end

  let(:github_account_id) { repository.provider_account_xid }
  let(:github_user) { Sawyer::Resource.new(Sawyer::Agent.new(''), id: github_account_id) }
  let(:client) do
    instance_double(Gitlab::GithubImport::Client, parallel?: true, octokit: instance_double(Octokit::Client))
  end

  subject(:response) { described_class.new(repository, current_user: user, token: token).execute }

  before do
    # Pinned: the flag can read as enabled in a local spec environment, which would hide the flag-off behavior.
    stub_feature_flags(github_import_reuse_user_credential: false)
    create(
      :import_sync_repository_state,
      repository: repository, domain: :source, state: :current, desired_generation: 1, synced_generation: 1
    )
    allow(Gitlab::GithubImport::Client).to receive(:new).with('new-access-token', host: nil, parallel: true)
      .and_return(client)
    allow(client.octokit).to receive(:user).and_return(github_user)
    allow(client).to receive(:create_hook).and_return({ id: 42 })
    allow(Import::Sync::Repositories::ReconcileWorker).to receive(:perform_async)
  end

  it 'restores the repository, stores the new token and requests an update' do
    expect(response).to be_success
    expect(repository.reload).to be_provider_canonical
    expect(project.reload.import_data.credentials).to eq(
      user: 'new-access-token', refresh_token: 'new-refresh-token', expires_at: 1_900_000_000
    )
    expect(repository.sync_states.find_by(domain: :source)).to have_attributes(state: 'pending', desired_generation: 2)
    expect(Import::Sync::Repositories::ReconcileWorker).to have_received(:perform_async).with(repository.id, 3)
  end

  it 'stores the new token before the repository is restored' do
    allow(client).to receive(:create_hook) do
      expect(project.reload.import_data.credentials).to include(user: 'new-access-token')

      { id: 42 }
    end

    expect(response).to be_success
  end

  context 'when the new token cannot be stored' do
    before do
      allow_next_found_instance_of(ProjectImportData) do |import_data|
        allow(import_data).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
      end
    end

    it 'returns an error and keeps the repository disconnected' do
      expect(response).to be_error
      expect(repository.reload).to be_disconnected
      expect(client).not_to have_received(:create_hook)
    end

    it 'tracks the error' do
      expect(::Gitlab::ErrorTracking).to receive(:track_exception)
        .with(instance_of(ActiveRecord::RecordInvalid), import_sync_repository_id: repository.id)

      expect(response).to be_error
    end
  end

  context 'when the new token does not expire' do
    let(:refresh_token) { nil }

    it 'drops the old refresh details' do
      expect(response).to be_success
      expect(project.reload.import_data.credentials).to eq(user: 'new-access-token')
    end
  end

  context 'when the import is linked to a stored GitHub credential' do
    before do
      credential = create(:import_user_credential, user: project.creator, access_token: 'revoked-token')
      project.import_data.update!(data: { 'user_credential_id' => credential.id, 'github_hostname' => 'github.com' })
    end

    it 'removes the link so later passes read the new token' do
      expect(response).to be_success
      expect(project.reload.import_data.data).to eq('github_hostname' => 'github.com')
      expect(Import::Github::RefreshOauthTokenService.new(project).current_token).to eq('new-access-token')
    end
  end

  context 'when the project has no import data' do
    before do
      project.import_data.destroy!
      project.reload
    end

    it 'stores the new token' do
      expect(response).to be_success
      expect(project.reload.import_data.credentials).to include(user: 'new-access-token')
    end
  end

  context 'when the token belongs to a different GitHub account' do
    let(:github_account_id) { repository.provider_account_xid + 1 }

    it 'keeps the repository disconnected and the stored token' do
      expect(response).to be_error
      expect(response.reason).to eq(:account_mismatch)
      expect(repository.reload).to be_disconnected
      expect(project.reload.import_data.credentials).to include(user: 'revoked-token')
      expect(Import::Sync::Repositories::ReconcileWorker).not_to have_received(:perform_async)
    end
  end

  context 'when GitHub returns an error after the account check' do
    before do
      allow(client).to receive(:create_hook).and_raise(Octokit::InternalServerError)
    end

    it 'keeps the repository disconnected with the new token' do
      expect(response).to be_error
      expect(response.reason).to eq(:provider_error)
      expect(repository.reload).to be_disconnected
      expect(project.reload.import_data.credentials).to include(user: 'new-access-token')
      expect(Import::Sync::Repositories::ReconcileWorker).not_to have_received(:perform_async)
    end
  end

  context 'when the user cannot update GitHub updates' do
    let(:user) { developer }

    it 'does not call GitHub or change the repository' do
      expect(response).to be_error
      expect(response.reason).to eq(:forbidden)
      expect(client.octokit).not_to have_received(:user)
      expect(repository.reload).to be_disconnected
      expect(project.reload.import_data.credentials).to include(user: 'revoked-token')
    end
  end

  context 'when github_import_reuse_user_credential is enabled' do
    # A linked row is only kept when it does not expire, so the link examples use a non-expiring token.
    let(:refresh_token) { nil }
    let(:expires_at) { nil }
    let(:github_host) { 'github.com' }
    let(:owner_credential) do
      create(
        :import_user_credential,
        user: maintainer, provider_account_xid: repository.provider_account_xid, access_token: 'owner-token'
      )
    end

    before do
      stub_feature_flags(github_import_reuse_user_credential: true)
      allow(Gitlab::GithubImport::Client).to receive(:new).with('new-access-token', host: nil).and_return(client)
      allow(token).to receive(:[]).and_return(nil)
      repository.update!(connected_by_user: maintainer)
      project.import_data.update!(data: { 'user_credential_id' => owner_credential.id })
    end

    it 'updates the linked row of the connected user and keeps the link' do
      expect(response).to be_success
      expect(owner_credential.reload.access_token).to eq('new-access-token')
      expect(project.reload.import_data.data).to include('user_credential_id' => owner_credential.id)
      expect(repository.reload.connected_by_user).to eq(maintainer)
      expect(repository).to be_provider_canonical
    end

    context 'when the new token expires' do
      let(:refresh_token) { 'new-refresh-token' }
      let(:expires_at) { 1_900_000_000 }

      it 'stores the row but does not link it, so sync keeps reading the copy' do
        expect(response).to be_success
        expect(owner_credential.reload.access_token).to eq('new-access-token')
        expect(project.reload.import_data.data).not_to have_key('user_credential_id')
        expect(repository.reload.connected_by_user).to eq(maintainer)
      end
    end

    context 'when another maintainer reconnects' do
      let_it_be(:other_maintainer) { create(:user, maintainer_of: project) }
      let(:user) { other_maintainer }

      it 'stores the token in that maintainer row, relinks and takes over the repository' do
        expect(response).to be_success
        new_credential = Import::UserCredential.for_account(
          user: other_maintainer, provider: :github, provider_host: github_host,
          provider_account_xid: repository.provider_account_xid
        ).first
        expect(new_credential.access_token).to eq('new-access-token')
        expect(project.reload.import_data.data).to include('user_credential_id' => new_credential.id)
        expect(repository.reload.connected_by_user).to eq(other_maintainer)
      end

      it "leaves the original owner's row untouched" do
        expect(response).to be_success
        expect(owner_credential.reload.attributes.slice('access_token', 'refresh_token', 'expires_at')).to eq(
          'access_token' => 'owner-token', 'refresh_token' => nil, 'expires_at' => nil
        )
      end

      it 'keeps the previous owner when the import data cannot be saved' do
        allow_next_found_instance_of(ProjectImportData) do |import_data|
          allow(import_data).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
        end

        expect(response).to be_error
        expect(repository.reload.connected_by_user).to eq(maintainer)
        expect(repository).to be_disconnected
      end

      it 'keeps the new credential row when the import data cannot be saved' do
        allow_next_found_instance_of(ProjectImportData) do |import_data|
          allow(import_data).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
        end

        expect(response).to be_error
        expect(Import::UserCredential.for_account(
          user: other_maintainer, provider: :github, provider_host: github_host,
          provider_account_xid: repository.provider_account_xid
        ).first.access_token).to eq('new-access-token')
        expect(project.reload.import_data.data).to include('user_credential_id' => owner_credential.id)
        expect(repository.reload.connected_by_user).to eq(maintainer)
      end

      it 'recovers from a unique conflict when storing the credential' do
        attempts = 0
        allow(Import::UserCredential).to receive(:find_or_initialize_by).and_wrap_original do |original, *args|
          attempts += 1
          raise ActiveRecord::RecordNotUnique if attempts == 1

          original.call(*args)
        end

        expect(response).to be_success
        expect(attempts).to eq(2)
        expect(project.reload.import_data.data).to include('user_credential_id' => anything)
        expect(repository.reload.connected_by_user).to eq(other_maintainer)
      end

      it 'looks up the GitHub user once' do
        expect(response).to be_success
        expect(client.octokit).to have_received(:user).once
      end
    end

    context 'when the import is from GitHub Enterprise' do
      let(:ghe_api) { 'https://ghe.example.com/api/v3' }

      before do
        # The service reads repository.project, which is not the same object as project here.
        repository.project.update!(import_url: 'https://ghe.example.com/octo-org/example.git')
        allow(Gitlab::GithubImport::Client).to receive(:new)
          .with('new-access-token', host: ghe_api, parallel: true).and_return(client)
      end

      it 'checks the token against the GitHub Enterprise API and stores the row for its host' do
        expect(response).to be_success
        expect(Gitlab::GithubImport::Client).to have_received(:new)
          .with('new-access-token', host: ghe_api, parallel: true)
        row = Import::UserCredential.for_account(
          user: maintainer, provider: :github, provider_host: 'ghe.example.com',
          provider_account_xid: repository.provider_account_xid
        ).first
        expect(row.access_token).to eq('new-access-token')
        expect(project.reload.import_data.data).to include('user_credential_id' => row.id)
      end
    end

    context 'when the token is for a different GitHub account than the linked row' do
      let(:owner_credential) do
        create(
          :import_user_credential,
          user: maintainer, provider_account_xid: repository.provider_account_xid + 1, access_token: 'owner-token'
        )
      end

      it 'uses the row for the token account, not the linked row' do
        expect(response).to be_success
        expect(owner_credential.reload.access_token).to eq('owner-token')
        row = Import::UserCredential.for_account(
          user: maintainer, provider: :github, provider_host: github_host,
          provider_account_xid: repository.provider_account_xid
        ).first
        expect(row.access_token).to eq('new-access-token')
        expect(project.reload.import_data.data).to include('user_credential_id' => row.id)
      end
    end

    context 'when the credential cannot be stored' do
      before do
        allow(Import::UserCredential).to receive(:store!).and_raise(ActiveRecord::RecordInvalid)
      end

      it 'returns an error and keeps the repository disconnected with the stored copy' do
        expect(response).to be_error
        expect(response.message).to eq('Failed to store the GitHub OAuth credential')
        expect(repository.reload).to be_disconnected
        expect(repository.connected_by_user).to eq(maintainer)
        expect(owner_credential.reload.access_token).to eq('owner-token')
        expect(project.reload.import_data.credentials).to include(user: 'revoked-token')
        expect(client).not_to have_received(:create_hook)
      end
    end

    context 'when the import URL has no parsable host' do
      before do
        repository.project.update_column(:import_url, 'https://?a kl3')
        allow(Gitlab::GithubImport::Client).to receive(:new)
          .with('new-access-token', host: 'https:///api/v3?a%20kl3', parallel: true).and_return(client)
      end

      it 'returns an error and stores no credential' do
        expect { response }.not_to change { Import::UserCredential.count }

        expect(response).to be_error
        expect(response.message).to eq('Failed to store the GitHub OAuth credential')
        expect(repository.reload).to be_disconnected
      end
    end
  end
end
