# frozen_string_literal: true

module Gitlab
  module Ci
    module Minutes
      # Tracks current remaining minutes in Redis for faster access and tracking
      # consumption of running builds.
      class CachedQuota
        include ::Gitlab::Utils::StrongMemoize

        TTL_REMAINING_MINUTES = 10.minutes
        TTL_BILLING_NAMESPACE_ID = 1.minute

        attr_reader :root_namespace

        def initialize(root_namespace)
          @root_namespace = root_namespace
        end

        def expire!
          ::Gitlab::Redis::SharedState.with do |redis|
            redis.unlink(cache_key)
          end
        end

        # Reduces the remaining minutes by the consumption argument.
        # Then returns the new balance of remaining minutes.
        def track_consumption(consumption)
          ::Gitlab::Redis::SharedState.with do |redis|
            if redis.exists?(cache_key) # rubocop:disable CodeReuse/ActiveRecord -- this is a Redis method, hence irrelevant
              redis.multi do |multi|
                multi.expire(cache_key, TTL_REMAINING_MINUTES)
                multi.incrbyfloat(cache_key, -consumption)
              end
            else
              current_balance = uncached_current_balance
              redis.multi do |multi|
                multi.set(cache_key, current_balance, nx: true, ex: TTL_REMAINING_MINUTES)
                multi.incrbyfloat(cache_key, -consumption)
              end
            end
          end.last.to_f
        end

        # We include the current month in the key so that the entry
        # automatically expires on the 1st of the month, when we reset compute minutes.
        def cache_key
          strong_memoize(:cache_key) do
            now = Time.current.utc
            "#{cache_key_prefix}:#{now.year}#{now.month}:remaining"
          end
        end

        private

        # @note The nominated group is in the key so a new nomination starts a fresh balance.
        def cache_key_prefix
          billing_namespace_id = cached_billing_namespace_id
          return "ci:minutes:namespaces:#{root_namespace.id}" unless billing_namespace_id

          "ci:minutes:organizations:#{root_namespace.organization_id}:namespaces:#{billing_namespace_id}"
        end

        # @note track_consumption runs on every job update and trace patch, so cache the nominated group briefly
        #   instead of loading the Organization and its billing namespace on each request. The flag is checked
        #   outside the cache, so turning it on or off applies at once; a new nomination applies within
        #   TTL_BILLING_NAMESPACE_ID. Groups in the default Organization skip both.
        def cached_billing_namespace_id
          return unless root_namespace.group_namespace?

          organization_id = root_namespace.organization_id
          return if ::Organizations::Organization.default?(organization_id)

          flag_actor = ::Organizations::Organization.actor_from_id(organization_id)
          return unless ::Feature.enabled?(:organization_billing, flag_actor)

          Rails.cache.fetch(
            "ci:minutes:organizations:#{organization_id}:billing_namespace_id",
            expires_in: TTL_BILLING_NAMESPACE_ID
          ) { root_namespace.organization_billing_namespace&.id }
        end

        def uncached_current_balance
          root_namespace.ci_minutes_usage.current_balance.to_f
        end
      end
    end
  end
end
