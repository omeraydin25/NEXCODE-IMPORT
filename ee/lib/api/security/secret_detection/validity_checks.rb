# frozen_string_literal: true

module API
  module Security
    module SecretDetection
      class ValidityChecks < ::API::Base
        feature_category :secret_detection
        urgency :low

        MAX_TOKENS_PER_REQUEST = 100

        helpers ::API::Helpers::RateLimiter

        helpers do
          def auth_project
            @auth_project ||= find_project!(params[:auth_project_id])
          end
        end

        before do
          authenticate!
          not_found! unless Feature.enabled?(:validity_checks_raw_token_api, auth_project)
          not_found! unless can?(current_user, :verify_secret_detection_raw_token, auth_project)

          check_rate_limit!(:validity_checks_raw_token_api, scope: { user: current_user })
          check_rate_limit!(:validity_checks_raw_token_namespace_api, scope: { namespace: auth_project.root_namespace })
        end

        # Runs after `before`, so callers the endpoint is not for still get 404.
        before_validation do
          # Workhorse and proxy access logs record the query string unmasked.
          bad_request!('tokens must be sent in the request body') if request.GET.key?('tokens')

          tokens = params[:tokens]
          bad_request!('tokens must be an array of objects') if tokens.is_a?(Array) && !tokens.all?(Hash)
        end

        namespace 'secret_detection' do
          desc 'Verify whether raw token values are active' do
            detail 'Verifies whether raw token values are active. The tokens can belong to anyone on the instance; ' \
              'auth_project_id only names the project that authorizes the call and scopes its rate limits. ' \
              'You must have the Developer or Security Manager role, or higher, for that project. ' \
              'Send tokens in the request body; tokens in the query string return 400. ' \
              'A request can hold up to 100 tokens. Maximum lengths are 4096 characters for raw_token, ' \
              '255 for token_type, and 64 for id and client_name. ' \
              'Partner tokens are sent to their vendor, at most 5 vendor calls and 10 seconds of vendor time ' \
              'per request. Tokens past either limit return partner_call_cap_reached and can be resent at once. ' \
              'Vendor calls are also limited to 10 a minute per user, and 20 a minute per top-level group and ' \
              'vendor. Tokens past those limits return rate_limited with retry_after.'
            success code: 200, model: ::API::Entities::Security::SecretDetection::RawTokenResults
            failure [
              { code: 400, message: 'Bad request' },
              { code: 401, message: 'Unauthorized' },
              { code: 403, message: 'Forbidden' },
              { code: 404, message: 'Not found' },
              { code: 429, message: 'Too many requests' }
            ]
            tags %w[validity_checks]
            hidden true
          end
          params do
            requires :auth_project_id, types: [String, Integer],
              desc: 'The ID or URL-encoded path of the project that authorizes the call'
            # Callers such as Tokinator and Omamori can share one user account, so the user alone
            # does not identify the calling system. Caller-declared: never authorize or rate limit on it.
            requires :client_name, type: String, limit: 64, allow_blank: false,
              regexp: /\A[a-zA-Z0-9][a-zA-Z0-9_.-]*\z/,
              desc: 'Caller-declared name of the calling system. Not verified.',
              documentation: { example: 'tokinator' }
            requires :tokens, type: Array, allow_blank: false, length: { min: 1, max: MAX_TOKENS_PER_REQUEST },
              desc: 'Tokens to verify' do
              requires :id, type: String, limit: 64, allow_blank: false,
                desc: 'Caller-chosen identifier returned in the result'
              requires :token_type, type: String, limit: 255, allow_blank: false,
                desc: 'The secret detection rule id of the token'
              requires :raw_token, type: String, limit: 4096, allow_blank: false, desc: 'The raw token value'
            end
          end
          route_setting :lifecycle, :experiment
          # A malformed token can carry the raw value under any key, so the API log omits the whole array.
          route_setting :log_safety, { unsafe: %w[tokens] }
          route_setting :tier, :ultimate
          route_setting :authorization, permissions: :verify_secret_detection_raw_token,
            boundary_type: :project, boundary_param: :auth_project_id
          post 'validity_checks_raw_token' do
            declared_params = declared(params, include_parent_namespaces: false)
            tokens = declared_params[:tokens]
            bad_request!('Token ids must be unique') if tokens.uniq { |token| token[:id] }.size != tokens.size

            result = ::Security::SecretDetection::ValidityChecks::VerifyRawTokensService.new(
              current_user: current_user,
              project: auth_project,
              tokens: tokens,
              client_name: declared_params[:client_name],
              organization_id: ::Current.organization.id
            ).execute

            not_found! unless result.success?

            status 200
            present result.payload, with: ::API::Entities::Security::SecretDetection::RawTokenResults
          end
        end
      end
    end
  end
end
