# frozen_string_literal: true

module Mutations
  module RateLimitable # rubocop:disable Gitlab/BoundedContexts -- shared by mutations in several bounded contexts
    extend ActiveSupport::Concern

    private

    def raise_if_rate_limited!(key, scope:, **options)
      return unless rate_limited?(key, scope: scope, **options)

      raise_resource_not_available_error!(Gitlab::ApplicationRateLimiter.throttled_error_message)
    end

    def rate_limited?(key, scope:, **options)
      request = context[:request]

      # Absent on non-HTTP entry points such as GraphqlChannel. Those are still
      # counted, just without the request log entry and the bypass header.
      return ::Gitlab::ApplicationRateLimiter.throttled?(key, scope: scope, **options) unless request

      ::Gitlab::ApplicationRateLimiter.throttled_request?(request, current_user, key, scope: scope, **options)
    end
  end
end
