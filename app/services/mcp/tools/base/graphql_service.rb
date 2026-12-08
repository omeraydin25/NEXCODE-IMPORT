# frozen_string_literal: true

# rubocop:disable Mcp/UseApiService -- does not depend directly on REST API
module Mcp
  module Tools
    module Base
      class GraphqlService < BaseService
        include Mcp::Tools::Concerns::Versionable
        include Mcp::Tools::Concerns::GranularTokenAuthorization
        extend Gitlab::Utils::Override

        class_attribute :rate_limit_key, instance_accessor: false, default: nil

        # @param key [Symbol] a key registered in the labkit rate-limit registry
        def self.rate_limit(key)
          self.rate_limit_key = key
        end

        def initialize(name:, version: nil)
          super(name: name)
          initialize_version(version)
        end

        override :set_cred
        def set_cred(current_user: nil, access_token: nil)
          @current_user = current_user
          @access_token = access_token
        end

        override :governed_containers
        def governed_containers(arguments)
          return super if ungovernable?

          tool_governed_containers(arguments) { |args| build_graphql_tool(args).governed_containers }
        end

        override :execute
        def execute(request: nil, params: nil)
          unless current_user.present?
            return Response.error("#{self.class.name}: current_user is not set", reason: Response::Reason::UNAUTHORIZED)
          end

          super
        end

        protected

        # Subclasses should override this to return their GraphQL tool class
        def graphql_tool_class
          raise NotImplementedError, "#{self.class.name}#graphql_tool_class must be implemented"
        end

        # Default implementation - can be overridden in subclasses
        def perform_default(_arguments = {})
          raise NoMethodError, "No implementation found for version #{version}"
        end

        override :perform
        def perform(arguments = {})
          return rate_limited_error if rate_limited?

          super
        end

        private

        def execute_graphql_tool(arguments)
          build_graphql_tool(arguments).execute
        end

        def build_graphql_tool(arguments)
          graphql_tool_class.new(
            current_user: current_user,
            params: arguments,
            version: version,
            access_token: access_token,
            request: request
          )
        end

        def rate_limited?
          key = self.class.rate_limit_key
          return false unless key && rate_limit_enabled?

          ::Gitlab::ApplicationRateLimiter.throttled?(key, scope: { user: current_user })
        end

        def rate_limit_enabled?
          true
        end

        def rate_limited_error
          key = self.class.rate_limit_key

          Response.rate_limited_error(
            ::Gitlab::ApplicationRateLimiter.throttled_error_message,
            retry_after: ::Gitlab::ApplicationRateLimiter.period_for(key),
            limit: key
          )
        end
      end
    end
  end
end
# rubocop:enable Mcp/UseApiService
