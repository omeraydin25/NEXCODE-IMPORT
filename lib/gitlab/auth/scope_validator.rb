# frozen_string_literal: true

# Wrapper around a RequestAuthenticator to
# perform authorization of scopes. Access is limited to
# only those methods needed to validate that an API user
# has at least one permitted scope.
module Gitlab
  module Auth
    class ScopeValidator
      MCP_TOOL_CALL_ENV_KEY = 'gitlab.mcp_tool_call'

      attr_reader :request_authenticator

      # @note Pass `request_scoped: false` for a validator kept beyond the request that
      #   built it, such as a subscription context: it turns off memoization.
      def initialize(api_user, request_authenticator, request_scoped: true)
        @api_user = api_user
        @request_authenticator = request_authenticator
        @request_scoped = request_scoped
        @validated = {}
      end

      def valid_for?(permitted)
        return true unless @api_user
        return true if permitted.none?

        # Asked once per authorized GraphQL type, field and resolver, over a handful
        # of scope sets. The answer cannot change within a request: it is read off
        # the one access token the authenticator memoizes, for the one request.
        return @validated[permitted] if memoize_validation? && @validated.key?(permitted)

        scopes = permitted.map { |s| API::Scope.new(s) }
        validated = @request_authenticator.valid_access_token?(scopes: scopes)

        @validated[permitted] = validated if memoize_validation?

        validated
      end

      def ai_workflow_request?
        request_authenticator.current_token_scopes.map(&:to_sym).include?(AI_WORKFLOW)
      end

      def permit_quick_actions?
        return false if request_authenticator.request.env[MCP_TOOL_CALL_ENV_KEY]

        scopes = request_authenticator.current_token_scopes.map(&:to_sym)
        return false if scopes.include?(AI_WORKFLOW)
        return false if scopes.include?(MCP_SCOPE) && !valid_for?([API_SCOPE])

        true
      end

      private

      # @note The flag is read once per validator: `valid_for?` runs about 1,750 times
      #   on a 50-issue GraphQL query.
      def memoize_validation?
        return false unless @request_scoped

        # TODO: Cleanup once https://gitlab.com/gitlab-org/gitlab/-/merge_requests/271383 is merged:
        # remove the `@memoize_validation` ivar and its early return below, and return the
        # `Feature.enabled?` call directly (it is then cached per request).
        return @memoize_validation unless @memoize_validation.nil?

        @memoize_validation = Feature.enabled?(:memoize_token_scope_validation, Feature.current_request)
      end
    end
  end
end
