# frozen_string_literal: true

module Mcp
  module Tools
    module Orbit
      module RateLimits
        private

        def query_throttled?
          ::Gitlab::ApplicationRateLimiter.throttled_request?(
            request, current_user, :orbit_query,
            scope: { user: current_user },
            users_allowlist: ::Gitlab::CurrentSettings.orbit_rate_limit_allowlist
          )
        end

        def rate_limited_error
          ::Mcp::Tools::Base::Response.rate_limited_error(
            ::Gitlab::ApplicationRateLimiter.throttled_error_message,
            retry_after: ::Gitlab::ApplicationRateLimiter.period_for(:orbit_query),
            limit: :orbit_query
          )
        end
      end
    end
  end
end
