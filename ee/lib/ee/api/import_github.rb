# frozen_string_literal: true

module EE
  module API
    module ImportGithub
      extend ActiveSupport::Concern

      GITHUB_COM_HOSTS = %w[github.com api.github.com].freeze

      # HTTP status for each reason Import::Sync::Github::PersonalAccessToken::RestoreService can fail with. An invalid
      # token is answered like every other rejected GitHub token on this API.
      RESTORE_ERROR_STATUSES = {
        not_allowed: 403,
        not_personal_access_token: 422,
        missing_import_data: 422,
        not_disconnected: 409,
        repository_unreadable: 422,
        repository_mismatch: 422,
        busy: 409,
        provider_unavailable: 503,
        provider_error: 422
      }.freeze

      prepended do
        resource :projects, requirements: ::API::NAMESPACE_OR_PROJECT_REQUIREMENTS do
          desc 'Restore GitHub updates with a new personal access token' do
            detail 'Reconnects a project that was imported from GitHub with a personal access token and with ' \
              'continuous sync, after GitHub updates were disconnected because the token was revoked or expired. ' \
              'The new token replaces the stored one. It must be able to read the GitHub repository the project ' \
              'was imported from. If the token cannot manage repository webhooks, GitHub updates are restored ' \
              'without a webhook and the response has a `warning`. Changes are then checked on a schedule. ' \
              'GitLab records a `github_updates_restored` audit event for the project. This endpoint shares a rate ' \
              'limit with starting imports from the UI and with file-based project imports. By default, the limit ' \
              'is six requests per minute for each user, and administrators can change it. Requires the ' \
              'Maintainer role for the project. This endpoint is not behind a feature flag, but it applies only to ' \
              'projects with GitHub updates, which depend on the `github_continuous_import` feature flag. The flag ' \
              'is disabled by default. This feature was introduced in GitLab 19.7.'
            success code: 200
            failure [
              { code: 400, message: 'Bad request' },
              { code: 401, message: 'Unauthorized' },
              { code: 403, message: 'Forbidden' },
              { code: 404, message: 'Not found' },
              { code: 409, message: 'Conflict' },
              { code: 422, message: 'Unprocessable entity' },
              { code: 429, message: 'Too many requests' },
              { code: 503, message: 'Service unavailable' }
            ]
            tags ['project_import']
          end
          params do
            requires :id, types: [String, Integer], desc: 'ID or URL-encoded path of the project.'
            requires :personal_access_token, type: String, allow_blank: false, desc: 'New GitHub personal access token.'
          end
          route_setting :tier, :premium
          route_setting :authorization, permissions: :restore_github_update, boundary_type: :project
          post ':id/import/github/sync/restore' do
            project = find_project!(params[:id])
            authorize! :restore_github_update, project

            check_rate_limit!(:project_import, scope: { user: current_user, action: :project_import })

            sync_repository = project.import_sync_repository
            not_found!('GitHub updates') unless sync_repository

            response = ::Import::Sync::Github::PersonalAccessToken::RestoreService
              .new(sync_repository, token: params[:personal_access_token], current_user: current_user)
              .execute

            if response.error?
              provider_unauthorized if response.reason == :invalid_token

              render_api_error!(response.message, RESTORE_ERROR_STATUSES.fetch(response.reason, 422))
            end

            payload = ::Import::Sync::GithubUpdatesStatusPresenter.new(sync_repository).to_h
            payload[:warning] = response.payload[:warning] if response.payload[:warning]

            status :ok
            payload
          end
        end

        helpers do
          extend ::Gitlab::Utils::Override

          override :prepare_continuous_sync!
          def prepare_continuous_sync!(import_params)
            return unless continuous_sync_requested?(import_params)

            # Runs before the client or the service exist, so a request for another host is rejected without
            # any call to it.
            unless github_com_host?(params[:github_hostname])
              unprocessable_entity!('Continuous sync is only available for github.com.')
            end

            # The service validates the host as a URL, so the default API host is used instead of github.com.
            import_params[:github_hostname] = nil
          end

          # @note Continuous sync is only offered for github.com, so the default API host is always used with it.
          override :github_host
          def github_host
            return super unless continuous_sync_requested?(params)

            nil
          end

          # @note The credential type comes from the entry point, never from request params. The API always
          #   authenticates with a personal access token.
          override :configure_import_service
          def configure_import_service(import_service)
            import_service.credential_type = :personal_access_token
          end

          # @note Routes that don't declare optional_stages (like the gists import) get it uncoerced, so a string or
          #   an array can arrive here instead of a hash.
          def continuous_sync_requested?(source)
            optional_stages = source[:optional_stages]
            return false unless optional_stages.is_a?(Hash)

            ::Gitlab::Utils.to_boolean(optional_stages[:continuous_sync], default: false)
          end

          # @note Accepts a blank host, or github.com and api.github.com with an optional https scheme. Anything
          #   else is rejected: other schemes, ports, credentials, paths and values that can't be parsed.
          def github_com_host?(value)
            return true if value.blank?

            value = value.strip
            value = "https://#{value}" unless value.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
            uri = Addressable::URI.parse(value)

            uri.scheme.casecmp?('https') &&
              GITHUB_COM_HOSTS.include?(uri.host.to_s.downcase) &&
              uri.userinfo.nil? && uri.port.nil? && uri.query.nil? && uri.fragment.nil? &&
              ['', '/'].include?(uri.path)
          rescue Addressable::URI::InvalidURIError
            false
          end
        end
      end
    end
  end
end
