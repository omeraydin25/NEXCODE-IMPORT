# frozen_string_literal: true

module Security
  module SecretDetection
    module ValidityChecks
      # Counts raw-token vendor calls per calling account, and per top-level namespace
      # and vendor. Neither uses a project's partner_* budget, which finding
      # verification spends.
      class VendorRateLimit
        include ::Gitlab::Loggable

        BY_USER = :validity_checks_raw_token_vendor_calls_by_user
        BY_NAMESPACE = :validity_checks_raw_token_vendor_calls_by_namespace

        # @param user [User] the calling account
        # @param namespace [Namespace] the top-level namespace the caller acts for
        def initialize(user:, namespace:)
          @user = user
          @namespace = namespace
        end

        # @note The namespace limit is peeked first, so a call it blocks doesn't spend the account's budget.
        #   The account limit spans vendors, so once it blocks, later vendors in the request skip Redis.
        # @param vendor [Symbol] the partner's rate limit key, shared by the vendor's token types
        # @return [Integer, nil] seconds to wait when a limit blocks the call. nil when both limits let it through
        #   and are charged for it.
        def charge(vendor)
          return @user_retry_after if @user_retry_after

          namespace_scope = { namespace: namespace, vendor: vendor }

          return blocked(BY_NAMESPACE, vendor) if limiter.peek(BY_NAMESPACE, scope: namespace_scope)

          if limiter.throttled?(BY_USER, scope: { user: user })
            @user_retry_after = blocked(BY_USER, vendor)
            return @user_retry_after
          end

          blocked(BY_NAMESPACE, vendor) if limiter.throttled?(BY_NAMESPACE, scope: namespace_scope)
        end

        private

        attr_reader :user, :namespace

        # @param key [Symbol] the limit that blocked the call
        # @param vendor [Symbol] the partner's rate limit key
        # @return [Integer] the limit's window in seconds, the same hint the endpoint's own 429 gives
        def blocked(key, vendor)
          retry_after = limiter.period_for(key).to_i

          ::Gitlab::AppJsonLogger.warn(
            build_structured_payload_labkit(
              Labkit::Fields::LOG_MESSAGE => 'Raw-token vendor call rate limited',
              Labkit::Fields::GL_USER_ID => user.id,
              Labkit::Fields::GL_ROOT_NAMESPACE_ID => namespace.id,
              rate_limit_key: key.to_s,
              vendor: vendor.to_s
            )
          )

          retry_after
        end

        # @return [Module] the application rate limiter
        def limiter
          ::Gitlab::ApplicationRateLimiter
        end
      end
    end
  end
end
