# frozen_string_literal: true

module Import
  module Sync
    module Github
      module Oauth
        # Reconnects a disconnected, OAuth-connected repository with a token from a new GitHub authorization.
        # It restores the repository, stores the token for later passes, and requests a pass for the changes
        # made on GitHub while it was disconnected.
        class ReconnectService
          REFRESH_CREDENTIAL_KEYS = %i[refresh_token expires_at refresh_token_expires_at].freeze

          def initialize(repository, current_user:, token:)
            @repository = repository
            @current_user = current_user
            @token = token
          end

          # @return [ServiceResponse]
          def execute
            unless Ability.allowed?(current_user, :update_github_update, project)
              return ServiceResponse.error(message: 'Forbidden', reason: :forbidden)
            end

            response = ReauthorizeService.new(
              repository, client: client, callback_url: repository.webhook_callback_url
            ).execute { |github_user| store_token(github_user) }
            return response if response.error?

            Repositories::RequestUpdateService.new(repository).execute

            response
          end

          private

          attr_reader :repository, :current_user, :token

          def project
            repository.project
          end

          def client
            ::Gitlab::GithubImport::Client.new(
              token.token,
              host: ::Gitlab::GithubImport.formatted_import_url(project),
              parallel: true
            )
          end

          # @note Runs in ReauthorizeService's block, after the account check and before the restore.
          #   No transaction: a RecordNotUnique retry inside one would fail on an aborted PG transaction.
          #   A failed later write keeps the credential row; the repository stays disconnected.
          # @return [ServiceResponse]
          def store_token(github_user)
            response = ServiceResponse.success
            credential_id = nil

            if reuse_credential?
              response = store_user_credential(github_user)
              return response if response.error?

              credential = Import::UserCredential.find(response.payload[:user_credential_id])
              # Sync ignores an expiring linked row, so only a non-expiring one is linked.
              credential_id = credential.id if credential.non_expiring?
            end

            store_copy(credential_id)
            repository.update!(connected_by_user: current_user) if reuse_credential?

            response
          rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
            ::Gitlab::ErrorTracking.track_exception(e, import_sync_repository_id: repository.id)
            ServiceResponse.error(message: 'Failed to store the GitHub OAuth credential')
          end

          # @note The copy is written with the flag on too: sync reads it when the linked row expires.
          def store_copy(credential_id)
            import_data = project.import_data || project.build_import_data
            import_data.credentials = import_data.credentials.to_h.except(*REFRESH_CREDENTIAL_KEYS).merge(
              user: token.token,
              **::Gitlab::GithubImport::OauthClient.refresh_credentials(token)
            )
            # With the flag off, a linked credential still holds the revoked token and is read before this copy.
            data = import_data.data.to_h.stringify_keys.except('user_credential_id')
            import_data.data = credential_id ? data.merge('user_credential_id' => credential_id) : data
            import_data.save!
          end

          def reuse_credential?
            ::Feature.enabled?(:github_import_reuse_user_credential, project)
          end

          def store_user_credential(github_user)
            ::Import::Github::StoreUserCredentialService
              .new(
                current_user, token,
                provider_host: ::Gitlab::Utils.parse_url(project.import_url)&.host,
                host: ::Gitlab::GithubImport.formatted_import_url(project),
                github_user: github_user
              )
              .execute
          end
        end
      end
    end
  end
end
