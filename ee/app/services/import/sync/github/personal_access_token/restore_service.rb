# frozen_string_literal: true

module Import
  module Sync
    module Github
      module PersonalAccessToken
        # Reconnects a disconnected repository that was imported with a personal access token. It replaces the stored
        # token with a new one, brings the repository back to the state it had before it was disconnected and
        # re-creates the webhook. Unlike Oauth::ReauthorizeService, the caller supplies the token itself: a personal
        # access token can't be re-authorized in the browser.
        class RestoreService
          include ::Gitlab::Utils::Executable
          include ::Gitlab::Utils::StrongMemoize

          # What the repository, the GitHub account and the stored token looked like before the restore, so a failure
          # can put them back.
          Previous = Struct.new(:token, :reason, :restore_to, :account_xid, :account_login)

          # The outcome of re-creating the webhook: a +warning+ when the repository stays connected without one, or
          # the +error+ response once the restore was rolled back. Both are nil when the webhook was created.
          WebhookResult = Struct.new(:warning, :error, keyword_init: true)

          # @param current_user [User] who restores GitHub updates, recorded in the audit event
          def initialize(repository, token:, current_user:)
            @repository = repository
            @token = token
            @current_user = current_user
          end

          # @return [ServiceResponse] on success the payload holds a +warning+ when the repository stays connected
          #   without a webhook, otherwise nil. On error the +reason+ says why.
          def execute
            error = precondition_error || token_error
            return error if error

            previous = restore_connection
            return error_response(:not_disconnected) unless previous

            webhook = enable_webhook_or_roll_back(previous)
            return webhook.error if webhook.error

            request_update
            record_restore

            ServiceResponse.success(payload: { warning: webhook.warning })
          end

          # @note The token is not part of the output, so it can't end up in a log line or an error report.
          def inspect
            "#<#{self.class.name} repository_id=#{repository.id}>"
          end

          private

          attr_reader :repository, :token, :current_user

          def project
            repository.project
          end

          def precondition_error
            return error_response(:not_allowed) unless Ability.allowed?(current_user, :restore_github_update, project)
            return error_response(:not_personal_access_token) unless repository.personal_access_token?
            return error_response(:not_disconnected) unless repository.disconnected?

            error_response(:missing_import_data) unless project.import_data
          end

          # @note Runs before anything is written. The numeric id keeps working if the repository was renamed or
          #   transferred. The GitHub account is read here too, so a failure to read it is reported before the
          #   token is replaced.
          # @return [ServiceResponse, nil] an error unless the new token reads the repository this row is bound to
          def token_error
            github_repository = client.repository(repository.provider_repository_xid)
            return error_response(:repository_mismatch) if github_repository[:id] != repository.provider_repository_xid

            github_account

            nil
          rescue Octokit::Unauthorized
            error_response(:invalid_token)
          rescue Octokit::ServerError, Faraday::Error
            # A connection failure or a timeout is not an Octokit error. The client retries connection failures on
            # both reads, but raises once the retries run out. It does not retry timeouts.
            error_response(:provider_unavailable)
          rescue Octokit::Forbidden, Octokit::NotFound => e
            # Exact classes only, so other Forbidden subclasses (like an abuse detection) are not reported as an
            # unreadable repository.
            return error_response(:repository_unreadable) if e.instance_of?(Octokit::Forbidden) ||
              e.instance_of?(Octokit::NotFound)

            error_response(:provider_error)
          rescue Octokit::Error
            error_response(:provider_error)
          end

          # @return [Previous, nil] what to roll back to, or nil if the repository was reconnected by someone else in
          #   the meantime
          def restore_connection
            repository.with_lock do
              next unless repository.disconnected?

              project.association(:import_data).reset
              previous = previous_state

              write_token(token)
              write_account(github_account[:id], github_account[:login])
              repository.restore!

              previous
            end
          end

          def previous_state
            Previous.new(
              project.import_data.credentials.to_h[:user],
              repository.disconnect_reason,
              repository.restore_authority_state,
              repository.provider_account_xid,
              repository.provider_account_login
            )
          end

          # @return [WebhookResult]
          def enable_webhook_or_roll_back(previous)
            WebhookResult.new(warning: enable_webhook)
          rescue Gitlab::ExclusiveLeaseHelpers::FailedToObtainLockError
            roll_back(previous, :busy)
          rescue Octokit::Unauthorized
            roll_back(previous, :invalid_token)
          rescue Octokit::ServerError, Faraday::Error
            roll_back(previous, :provider_unavailable)
          rescue Octokit::Error
            roll_back(previous, :provider_error)
          rescue StandardError
            roll_back(previous)
            raise
          end

          # @return [String, nil] the warning when GitHub did not allow creating the webhook
          def enable_webhook
            Oauth::WebhookManagementService
              .new(repository, client: client, callback_url: repository.webhook_callback_url)
              .enable

            nil
          rescue Octokit::Forbidden, Octokit::NotFound => e
            # Exact classes only, so rate limits (Forbidden subclasses) still fail the restore.
            raise unless e.instance_of?(Octokit::Forbidden) || e.instance_of?(Octokit::NotFound)

            # Not recorded as an import failure: that belongs to the import, which finished long ago.
            MissingWebhookService.new(project, error_source: self.class.name, record_failure: false).execute(e)
          end

          # @note Leaves the repository ready for another attempt, rather than "connected" with a token that can't
          #   work.
          # @return [WebhookResult] holding the error response, or no error when no +reason+ is given
          def roll_back(previous, reason = nil)
            # The lock reloads the row. The restore is committed before the webhook is created, so something else can
            # have moved the repository since.
            repository.with_lock { restore_previous(previous) }

            WebhookResult.new(error: (error_response(reason) if reason))
          end

          # @note Only undoes the restore while nothing else has moved the repository. Disconnecting it again would
          #   drop a stop request that arrived in the meantime, and the stop needs a token that works: the new one
          #   was just accepted by GitHub, the old one was not.
          def restore_previous(previous)
            unless [previous.restore_to, 'disconnected'].include?(repository.authority_state)
              ::Gitlab::GithubImport::Logger.info(
                message: 'keeping the restored token, the repository changed while the webhook was created',
                import_sync_repository_id: repository.id,
                authority_state: repository.authority_state
              )

              return
            end

            write_token(previous.token)
            write_account(previous.account_xid, previous.account_login)
            repository.disconnect!(previous.reason, restore_to: previous.restore_to) unless repository.disconnected?
          end

          # @note Changes missed while the repository was disconnected are picked up by the first pass. Only a
          #   repository that GitHub already owns can be updated; one restored to provisioning is handled by its
          #   import.
          # @note The restore is committed: a failure here must not turn it into an error, or skip the audit event.
          #   The scheduled checks pick up what the catch-up would have.
          def request_update
            return unless repository.provider_canonical?

            ::Import::Sync::Repositories::RequestUpdateService.new(repository).execute
          rescue ::Import::Sync::Errors::InactiveAuthorityError
            # Something else changed the repository after the restore, like a stop request.
            ::Gitlab::GithubImport::Logger.info(
              message: 'skipping catch-up after restore, GitHub updates are not active',
              import_sync_repository_id: repository.id
            )
          rescue StandardError => e
            ::Gitlab::ErrorTracking.track_exception(e, import_sync_repository_id: repository.id)
          end

          # @param value [String, nil] nil removes the token. A rollback to a project that had none must not store
          #   an empty one.
          def write_token(value)
            import_data = project.import_data
            credentials = import_data.credentials.to_h
            import_data.credentials = value.nil? ? credentials.except(:user) : credentials.merge(user: value)
            import_data.save!
          end

          # @note Without this the row keeps naming the account of the old token.
          def write_account(xid, login)
            repository.update!(provider_account_xid: xid, provider_account_login: login)
          end

          # @note The restore is committed: a failure here must not hide it, or turn a restored repository into an
          #   error.
          def record_restore
            ::Gitlab::Audit::Auditor.audit(
              name: 'github_updates_restored',
              author: current_user,
              scope: project,
              target: project,
              message: 'Restored GitHub updates with a new personal access token'
            )
          rescue StandardError => e
            ::Gitlab::ErrorTracking.track_exception(e, import_sync_repository_id: repository.id)
          end

          def client
            ::Gitlab::GithubImport.new_client_for(project, token: token, parallel: true)
          end
          strong_memoize_attr :client

          # @note Client#user fetches a user by login, so this goes through Octokit directly to get the authenticated
          #   account, like Oauth::ReauthorizeService does. The call is wrapped like the client's own requests, so a
          #   GitHub rate limit raises Gitlab::GithubImport::RateLimitError (a 429) instead of an Octokit error, and a
          #   connection failure is retried.
          def github_account
            client.with_rate_limit { client.octokit.user.to_h }
          end
          strong_memoize_attr :github_account

          def error_response(reason)
            ServiceResponse.error(message: message_for(reason), reason: reason)
          end

          def message_for(reason)
            case reason
            when :not_allowed then s_('GithubImport|You are not allowed to restore GitHub updates for this project.')
            when :not_personal_access_token
              s_('GithubImport|Only a repository imported with a personal access token can be restored with a ' \
                'new token.')
            when :not_disconnected then s_('GithubImport|GitHub updates are not disconnected.')
            when :missing_import_data then s_('GithubImport|The import data of this project is missing.')
            when :invalid_token then s_('GithubImport|GitHub rejected the personal access token.')
            when :repository_unreadable
              s_('GithubImport|The personal access token cannot read the GitHub repository.')
            when :repository_mismatch
              s_('GithubImport|The personal access token reads a different GitHub repository.')
            when :busy then s_('GithubImport|GitHub updates are still being changed. Try again.')
            when :provider_unavailable then s_('GithubImport|GitHub is not available. Try again later.')
            else s_('GithubImport|GitHub did not accept the request.')
            end
          end
        end
      end
    end
  end
end
