# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Sync::Github::PersonalAccessToken::RestoreService, feature_category: :importers do
  include ExclusiveLeaseHelpers

  let_it_be_with_reload(:project) { create(:project, :import_started, import_type: 'github') }
  let_it_be(:user) { create(:user, maintainer_of: project) }
  let_it_be_with_reload(:repository) do
    create(:import_sync_repository, :personal_access_token, :token_revoked, project: project)
  end

  let(:old_token) { 'ghp_old_token' }
  let(:new_token) { 'ghp_new_token' }

  let(:github_repository) { { id: repository.provider_repository_xid } }
  let(:github_account) { { id: 987_654, login: 'new-github-user' } }
  let(:octokit) { instance_double(Octokit::Client, user: github_account) }
  let(:client) do
    instance_double(Gitlab::GithubImport::Client, parallel?: true, repository: github_repository, octokit: octokit,
      create_hook: { id: 42 })
  end

  let!(:original_account) { repository.slice(:provider_account_xid, :provider_account_login).symbolize_keys }

  subject(:service) { described_class.new(repository, token: new_token, current_user: user) }

  def stored_token
    project.reload.import_data.credentials[:user]
  end

  before do
    project.import_data ||= project.build_import_data
    project.import_data.merge_credentials(user: old_token)
    project.import_data.save!

    allow(Gitlab::GithubImport).to receive(:new_client_for)
      .with(project, token: new_token, parallel: true).and_return(client)
    allow(client).to receive(:with_rate_limit).and_yield
    allow(Import::Sync::Repositories::ReconcileWorker).to receive(:perform_async)
  end

  describe '#execute' do
    it 'replaces the stored token and reconnects the repository' do
      response = service.execute

      expect(response).to be_success
      expect(stored_token).to eq(new_token)
      expect(repository.reload).to have_attributes(
        authority_state: 'provider_canonical',
        disconnect_reason: nil,
        restore_authority_state: nil,
        consecutive_auth_failures: 0
      )
    end

    it 'records the GitHub account the new token belongs to' do
      service.execute

      expect(repository.reload).to have_attributes(
        provider_account_xid: github_account[:id],
        provider_account_login: github_account[:login]
      )
    end

    it 'leaves who connected the repository alone' do
      expect { service.execute }.not_to change { repository.reload.connected_by_user_id }
    end

    it 'reads the repository by its stable GitHub id with the new token' do
      expect(client).to receive(:repository).with(repository.provider_repository_xid).and_return(github_repository)

      service.execute
    end

    it 'creates the webhook' do
      expect(client).to receive(:create_hook).with(
        repository.provider_repository_xid,
        a_hash_including(url: repository.webhook_callback_url),
        anything
      ).and_return({ id: 42 })

      service.execute

      expect(repository.reload.provider_webhook_xid).to eq(42)
    end

    it 'requests an update so changes missed while disconnected are picked up' do
      expect(Import::Sync::Repositories::ReconcileWorker).to receive(:perform_async).with(repository.id, anything)

      service.execute
    end

    it 'has no warning' do
      expect(service.execute.payload).to eq({ warning: nil })
    end

    it 'audits the restore with the user who requested it' do
      expect(::Gitlab::Audit::Auditor).to receive(:audit).once.with(
        name: 'github_updates_restored',
        author: user,
        scope: project,
        target: project,
        message: 'Restored GitHub updates with a new personal access token'
      )

      service.execute
    end

    it 'does not fail the restore when the audit event cannot be recorded' do
      allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(StandardError)
      expect(Gitlab::ErrorTracking).to receive(:track_exception)
        .with(an_instance_of(StandardError), import_sync_repository_id: repository.id)

      expect(service.execute).to be_success
      expect(repository.reload).to be_provider_canonical
    end

    context 'when the repository was disconnected before the import took over' do
      before do
        repository.update!(authority_state: :disconnected, restore_authority_state: :provisioning)
      end

      it 'restores the repository to the state it had without requesting an update' do
        expect(Import::Sync::Repositories::ReconcileWorker).not_to receive(:perform_async)

        expect(service.execute).to be_success
        expect(repository.reload).to be_provisioning
      end
    end

    context 'when the repository stops being active before the update is requested' do
      before do
        allow_next_instance_of(Import::Sync::Repositories::RequestUpdateService) do |update_service|
          allow(update_service).to receive(:execute).and_raise(Import::Sync::Errors::InactiveAuthorityError)
        end
      end

      it 'keeps the restore and still audits it' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).once

        expect(service.execute).to be_success
        expect(stored_token).to eq(new_token)
      end

      it 'does not report it as an error' do
        expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

        service.execute
      end
    end

    context 'when requesting the update fails' do
      before do
        allow(Import::Sync::Repositories::ReconcileWorker).to receive(:perform_async).and_raise(StandardError)
      end

      it 'keeps the restore, reports the error and still audits it' do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(StandardError), import_sync_repository_id: repository.id)
        expect(::Gitlab::Audit::Auditor).to receive(:audit).once

        expect(service.execute).to be_success
        expect(repository.reload).to be_provider_canonical
      end
    end

    context 'when a webhook is already recorded' do
      before do
        repository.update!(provider_webhook_xid: 7)
      end

      it 'does not create a second one' do
        expect(client).not_to receive(:create_hook)

        expect(service.execute).to be_success
        expect(repository.reload.provider_webhook_xid).to eq(7)
      end
    end

    context 'when the user is not allowed to restore GitHub updates' do
      let_it_be(:developer) { create(:user, developer_of: project) }

      subject(:service) { described_class.new(repository, token: new_token, current_user: developer) }

      it 'returns an error without calling GitHub or touching the stored token' do
        expect(Gitlab::GithubImport).not_to receive(:new_client_for)
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:not_allowed)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the project is pending deletion' do
      before do
        project.update!(marked_for_deletion_at: Time.current, pending_delete: true)
      end

      it 'returns an error without touching the stored token' do
        expect(Gitlab::GithubImport).not_to receive(:new_client_for)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:not_allowed)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the repository was imported with OAuth' do
      before do
        repository.update!(credential_type: :oauth)
      end

      it 'returns an error without calling GitHub or touching the stored token' do
        expect(Gitlab::GithubImport).not_to receive(:new_client_for)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:not_personal_access_token)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the repository is not disconnected' do
      before do
        repository.update!(authority_state: :provider_canonical, disconnect_reason: nil, restore_authority_state: nil)
      end

      it 'returns an error without calling GitHub or touching the stored token' do
        expect(Gitlab::GithubImport).not_to receive(:new_client_for)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:not_disconnected)
        expect(stored_token).to eq(old_token)
      end
    end

    context 'when the project has no import data' do
      before do
        project.import_data.destroy!
        project.reload
      end

      it 'returns an error and leaves the repository disconnected' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:missing_import_data)
        expect(repository.reload).to be_disconnected
      end
    end

    shared_examples 'a rejected token' do |reason|
      it 'returns an error and leaves the token, state and webhook alone' do
        expect(client).not_to receive(:create_hook)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(reason)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
        expect(repository).to be_disconnected_because_token_revoked
        expect(repository).to have_attributes(original_account)
      end
    end

    context 'when GitHub rejects the new token' do
      before do
        allow(client).to receive(:repository).and_raise(Octokit::Unauthorized)
      end

      it_behaves_like 'a rejected token', :invalid_token
    end

    context 'when the token cannot see the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Octokit::NotFound)
      end

      it_behaves_like 'a rejected token', :repository_unreadable
    end

    context 'when GitHub forbids reading the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Octokit::Forbidden)
      end

      it_behaves_like 'a rejected token', :repository_unreadable
    end

    context 'when GitHub rejects the token while reading the account' do
      before do
        allow(octokit).to receive(:user).and_raise(Octokit::Unauthorized)
      end

      it_behaves_like 'a rejected token', :invalid_token
    end

    context 'when GitHub is not available while reading the account' do
      before do
        allow(octokit).to receive(:user).and_raise(Octokit::BadGateway)
      end

      it_behaves_like 'a rejected token', :provider_unavailable
    end

    context 'when the account read goes through the client rate limit handling' do
      it 'reads the authenticated account inside with_rate_limit' do
        expect(client).to receive(:with_rate_limit).at_least(:once).and_yield
        expect(octokit).to receive(:user).and_return(github_account)

        expect(service.execute).to be_success
      end
    end

    context 'when GitHub rate limits the account read' do
      before do
        allow(client).to receive(:with_rate_limit).and_raise(Gitlab::GithubImport::RateLimitError)
      end

      it 'lets the rate limit error propagate and changes nothing' do
        expect { service.execute }.to raise_error(Gitlab::GithubImport::RateLimitError)

        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
        expect(repository).to have_attributes(original_account)
      end
    end

    context 'when the token reads a different repository' do
      let(:github_repository) { { id: repository.provider_repository_xid + 1 } }

      it_behaves_like 'a rejected token', :repository_mismatch
    end

    context 'when GitHub is not available while reading the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Octokit::BadGateway)
      end

      it_behaves_like 'a rejected token', :provider_unavailable
    end

    context 'when the connection to GitHub fails while reading the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Faraday::ConnectionFailed.new('connection refused'))
      end

      it_behaves_like 'a rejected token', :provider_unavailable
    end

    context 'when the request to GitHub times out while reading the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Faraday::TimeoutError)
      end

      it_behaves_like 'a rejected token', :provider_unavailable
    end

    context 'when GitHub answers with another client error while reading the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Octokit::UnprocessableEntity)
      end

      it_behaves_like 'a rejected token', :provider_error
    end

    context 'when GitHub answers with a Forbidden subclass while reading the repository' do
      before do
        allow(client).to receive(:repository).and_raise(Octokit::AbuseDetected)
      end

      it_behaves_like 'a rejected token', :provider_error
    end

    context 'when GitHub rate limits the repository read' do
      before do
        allow(client).to receive(:repository).and_raise(Gitlab::GithubImport::RateLimitError)
      end

      it 'lets the rate limit error propagate and changes nothing' do
        expect { service.execute }.to raise_error(Gitlab::GithubImport::RateLimitError)

        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub does not allow creating the webhook' do
      [Octokit::Forbidden, Octokit::NotFound].each do |error|
        context "with #{error}" do
          before do
            allow(client).to receive(:create_hook).and_raise(error)
          end

          it 'stays connected with the new token and no webhook, and returns a warning' do
            response = service.execute

            expect(response).to be_success
            expect(response.payload[:warning]).to include('GitHub did not allow creating a webhook')
            expect(stored_token).to eq(new_token)
            expect(repository.reload).to have_attributes(
              authority_state: 'provider_canonical', provider_webhook_xid: nil
            )
          end

          it 'handles it through MissingWebhookService without recording an import failure' do
            expect(Import::Sync::Github::MissingWebhookService).to receive(:new)
              .with(project, error_source: described_class.name, record_failure: false).and_call_original

            expect { service.execute }.not_to change { project.import_failures.count }
          end

          it 'still requests an update' do
            expect(Import::Sync::Repositories::ReconcileWorker).to receive(:perform_async)

            service.execute
          end
        end
      end
    end

    context 'when GitHub answers with another client error while creating the webhook' do
      before do
        allow(client).to receive(:create_hook).and_raise(Octokit::UnprocessableEntity)
      end

      it 'rolls back the token and the state' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:provider_error)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
        expect(repository).to be_disconnected_because_token_revoked
        expect(repository).to be_restore_to_provider_canonical
        expect(repository).to have_attributes(original_account)
      end

      it 'does not request an update or audit a restore' do
        expect(Import::Sync::Repositories::ReconcileWorker).not_to receive(:perform_async)
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        service.execute
      end
    end

    context 'when the project has no stored credentials at all' do
      before do
        project.import_data.update!(credentials: nil)
      end

      it 'stores the new token instead of failing on the missing credentials' do
        expect(service.execute).to be_success
        expect(stored_token).to eq(new_token)
      end

      it 'rolls back without storing an empty token' do
        allow(client).to receive(:create_hook).and_raise(Octokit::UnprocessableEntity)

        expect(service.execute).to be_error

        expect(project.reload.import_data.credentials.to_h).not_to have_key(:user)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the project had no stored token before the restore' do
      before do
        project.import_data.update!(credentials: {})
        allow(client).to receive(:create_hook).and_raise(Octokit::UnprocessableEntity)
      end

      it 'rolls back without storing an empty token' do
        expect(service.execute).to be_error

        expect(project.reload.import_data.credentials).not_to have_key(:user)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub answers with a server error while creating the webhook' do
      before do
        allow(client).to receive(:create_hook).and_raise(Octokit::BadGateway)
      end

      it 'rolls back and reports the provider as unavailable' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:provider_unavailable)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the connection to GitHub fails while creating the webhook' do
      before do
        allow(client).to receive(:create_hook).and_raise(Faraday::ConnectionFailed.new('connection refused'))
      end

      it 'rolls back and reports the provider as unavailable' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:provider_unavailable)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub rejects the token while creating the webhook' do
      before do
        allow(client).to receive(:create_hook).and_raise(Octokit::Unauthorized)
      end

      it 'rolls back the token and the state' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:invalid_token)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when GitHub answers with a Forbidden subclass while creating the webhook' do
      before do
        allow(client).to receive(:create_hook).and_raise(Octokit::TooManyRequests)
      end

      it 'rolls back instead of staying connected without a webhook' do
        expect(Import::Sync::Github::MissingWebhookService).not_to receive(:new)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:provider_error)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when the rejected token disconnects the repository while creating the webhook' do
      before do
        repository.update!(consecutive_auth_failures: Import::Sync::Repository::MAX_CONSECUTIVE_AUTH_FAILURES - 1)
        allow(client).to receive(:create_hook).and_raise(Octokit::Unauthorized)
      end

      it 'rolls back the token and keeps the disconnect that was just recorded' do
        expect(repository).to receive(:disconnect!).once.and_call_original

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:invalid_token)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected_because_token_revoked
        expect(repository).to have_attributes(original_account)
      end
    end

    context 'when GitHub rate limits the webhook creation' do
      before do
        allow(client).to receive(:create_hook).and_raise(Gitlab::GithubImport::RateLimitError)
      end

      it 'rolls back and lets the rate limit error propagate' do
        expect { service.execute }.to raise_error(Gitlab::GithubImport::RateLimitError)

        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when a stop request arrives while the webhook is created' do
      before do
        allow(client).to receive(:create_hook) do
          repository.class.find(repository.id).update!(authority_state: :cutting_over)

          raise Octokit::BadGateway
        end
      end

      it 'reports the error but keeps the stop request instead of disconnecting the repository again' do
        expect(repository).not_to receive(:disconnect!)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:provider_unavailable)
        expect(repository.reload).to be_cutting_over
      end

      it 'keeps the new token and account, which the stop needs to work' do
        service.execute

        expect(stored_token).to eq(new_token)
        expect(repository.reload).to have_attributes(
          provider_account_xid: github_account[:id],
          provider_account_login: github_account[:login]
        )
      end

      it 'logs why it did not roll back' do
        expect(Gitlab::GithubImport::Logger).to receive(:info).with(
          hash_including(import_sync_repository_id: repository.id, authority_state: 'cutting_over')
        )

        service.execute
      end

      it 'does not request an update or audit a restore' do
        expect(Import::Sync::Repositories::ReconcileWorker).not_to receive(:perform_async)
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        service.execute
      end
    end

    context 'when another webhook change holds the lease' do
      before do
        stub_exclusive_lease_taken("import_sync:repository:#{repository.id}:webhook")
      end

      it 'rolls back and reports the repository as busy' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:busy)
        expect(stored_token).to eq(old_token)
        expect(repository.reload).to be_disconnected
      end
    end

    context 'when another request reconnects the repository after the token check' do
      before do
        allow(client).to receive(:repository) do
          repository.class.find(repository.id).restore!
          github_repository
        end
      end

      it 'returns an error and keeps the stored token' do
        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:not_disconnected)
        expect(stored_token).to eq(old_token)
      end
    end

    it 'never logs or returns the token' do
      allow(client).to receive(:create_hook).and_raise(Octokit::Forbidden)

      expect(Gitlab::GithubImport::Logger).to receive(:warn).at_least(:once) do |payload|
        expect(payload.to_s).not_to include(new_token)
      end

      response = service.execute

      expect(response.to_h.to_s).not_to include(new_token)
      expect(service.inspect).not_to include(new_token)
    end
  end
end
