# frozen_string_literal: true

module Onboarding
  # The welcome steps call the group and project create services directly, so they share the
  # per-user `groups_create` and `projects_create` budgets that the UI and API check.
  module NamespaceCreateRateLimitable
    extend ActiveSupport::Concern

    private

    # @param keys [Array<Symbol>] the rate limit keys of the welcome step, checked in order
    # @return [void]
    def check_namespace_create_rate_limits!(keys)
      keys.each do |key|
        # With the flag off, over-limit requests are still counted and logged, to see who would be rejected.
        check_rate_limit!(key, scope: { user: current_user }) do
          next unless ::Feature.enabled?(:enforce_onboarding_namespace_create_rate_limit, current_user)

          render plain: ::Gitlab::ApplicationRateLimiter.throttled_error_message, status: :too_many_requests
        end

        break if performed?
      end

      nil
    end
  end
end
