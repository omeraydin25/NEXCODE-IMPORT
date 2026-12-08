# frozen_string_literal: true

module GitlabSubscriptions
  module BilledUsersScanRateLimitHelpers
    def exhaust_billed_users_scan_rate_limit(user, namespace, key: :billed_users_scan_per_minute)
      limit = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits.limit_for(key)

      Gitlab::ApplicationRateLimiter.throttled?(key, scope: { user: user, namespace: namespace }, cost: limit)
    end
  end
end
