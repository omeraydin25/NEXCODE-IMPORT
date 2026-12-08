# frozen_string_literal: true

module Gitlab
  module RateLimit
    # Charges the time spent computing participants ({Participable#raw_participants}) to the
    # participant_walk_seconds rate limit. Only requests that {.start} a budget are charged, so
    # computations in other requests and in Sidekiq jobs only pay for the request store lookup.
    class ParticipantWalkBudget
      KEY = :participant_walk_seconds
      STORE_KEY = :participant_walk_budget

      class << self
        # @param scope [Hash{Symbol => User, String}] the rate limit scope, `{ user: }` or `{ ip: }`
        # @return [void]
        def start(scope)
          ::Gitlab::SafeRequestStore[STORE_KEY] = new(scope)

          nil
        end

        # @return the block's result
        def measure(&)
          budget = ::Gitlab::SafeRequestStore[STORE_KEY]
          return yield unless budget

          budget.measure(&)
        end
      end

      # @param scope [Hash{Symbol => User, String}] the rate limit scope, `{ user: }` or `{ ip: }`
      def initialize(scope)
        @scope = scope
        @measuring = false
      end

      # @return the block's result
      # @note A computation nested in another one is charged as part of the outer one.
      def measure
        return yield if @measuring

        @measuring = true
        started_at = ::Gitlab::Metrics::System.monotonic_time

        begin
          yield
        ensure
          @measuring = false
          charge(::Gitlab::Metrics::System.monotonic_time - started_at)
        end
      end

      private

      attr_reader :scope

      # @param seconds [Float]
      # @return [void]
      # @note Only adds the cost: callers check the budget before computing participants. Runs in an `ensure`,
      #   so it must not replace the result or the exception of the computation.
      def charge(seconds)
        ::Gitlab::ApplicationRateLimiter.throttled?(KEY, scope: scope, cost: seconds)

        nil
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, rate_limit_key: KEY.to_s)

        nil
      end
    end
  end
end
