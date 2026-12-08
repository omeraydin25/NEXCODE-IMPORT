# frozen_string_literal: true

module API
  module Internal
    # Called by gitway (https://gitlab.com/gitlab-org/gitway), the proxy in front of Gitaly. It
    # authenticates with the gitlab-shell secret, like Gitaly does.
    class Gitway < ::API::Base
      before do
        authenticate_by_gitlab_shell_token!
      end

      namespace 'internal' do
        namespace 'gitway' do
          desc 'Store the uuid gitway assigned a repository' do
            detail 'gitway assigns a repository its uuid the first time it sees an RPC for it, and ' \
              'reports it here so Rails can store it on the repository row. Storing the uuid already ' \
              'stored is a success. A different uuid is a 409 with error uuid_mismatch and the stored ' \
              'repository_uuid. A uuid another repository holds is a 409 with error uuid_taken. A 404 ' \
              'can be transient while Rails is still creating the repository. Retry a 404 or 429 later. ' \
              'Geo secondaries do not call it.'
            success code: 204
            failure [
              { code: 400, message: 'Bad Request' },
              { code: 401, message: 'Unauthorized' },
              { code: 404, message: 'Not found' },
              { code: 409, message: 'Conflict' },
              { code: 422, message: 'Unprocessable entity' },
              { code: 429, message: 'Too many requests' }
            ]
            tags %w[internal]
          end
          params do
            requires :storage, type: String, allow_blank: false, desc: 'Name of the storage the repository is on.'
            requires :relative_path, type: String, allow_blank: false,
              desc: "The repository's path relative to the storage."
            requires :uuid, type: String, allow_blank: false, desc: 'The uuid gitway assigned the repository.'
          end
          route_setting :authorization, skip_granular_token_authorization: :gitlab_shell_token_auth
          put '/uuid_backfill', feature_category: :gitaly do
            # Per storage, so newly seen repositories on one Gitaly node can't use up another's budget.
            check_rate_limit!(:gitway_repository_uuid, scope: { storage: params[:storage] }, user: nil)

            result = ::Repositories::SetUuidService.new(
              storage: params[:storage], relative_path: params[:relative_path], uuid: params[:uuid]
            ).execute

            next status(204) if result.success?

            case result.reason
            when :invalid_uuid
              bad_request!(result.message)
            when :not_found
              not_found!('Repository')
            when :uuid_mismatch, :uuid_taken
              error!({ error: result.reason, message: result.message, **result.payload }, 409)
            else
              # The service returns no other reasons today. Fail visibly rather than 204 an unknown error.
              render_api_error!(result.message, 422)
            end
          end
        end
      end
    end
  end
end
