# frozen_string_literal: true

require 'active_support/core_ext/hash/deep_merge'

module Gitlab
  module Redis
    class RateLimiting < ::Gitlab::Redis::Wrapper
      DEFAULT_CLIENT_OPTIONS = {
        read_timeout: 1,
        connect_timeout: 0.5,
        write_timeout: 1,
        # reconnect_attempts 0 does not make total retries 0.
        # there are 3 additional retries from the router itself
        reconnect_attempts: 0,
        # circuit breaker configuration is reflected per shard-node
        # not on the whole client
        circuit_breaker: {
          error_threshold: 8,
          error_threshold_timeout: 10,
          error_timeout: 10,
          success_threshold: 2
        }
      }.freeze

      # Applied on top of DEFAULT_CLIENT_OPTIONS when the config has no cluster nodes.
      # Without the cluster router, the reconnect attempt is the only retry.
      NON_CLUSTER_CLIENT_OPTIONS = {
        reconnect_attempts: 1,
        circuit_breaker: { error_threshold: 4 }
      }.freeze

      class << self
        # The data we store on RateLimiting used to be stored on Cache.
        def config_fallback
          Cache
        end

        def log_if_using_cache_config
          return unless params.except(:custom) == config_fallback.params.except(:custom)

          Gitlab::AppLogger.info(
            message: "Rate limiting Redis uses the same config as #{config_fallback.store_name}",
            store: store_name,
            fallback_store: config_fallback.store_name
          )
        end

        # Rescue Redis errors so we do not take the site down when the rate limiting instance is down
        def with_suppressed_errors(&block)
          with(&block)
        rescue ::Redis::BaseError, ::RedisClient::Error => e
          Gitlab::ErrorTracking.track_and_raise_for_dev_exception(e)
        end

        private

        def init_redis(config)
          super(default_client_options(config).deep_merge(config))
        end

        def default_client_options(config)
          return DEFAULT_CLIENT_OPTIONS if config[:nodes].present?

          DEFAULT_CLIENT_OPTIONS.deep_merge(NON_CLUSTER_CLIENT_OPTIONS)
        end
      end
    end
  end
end
