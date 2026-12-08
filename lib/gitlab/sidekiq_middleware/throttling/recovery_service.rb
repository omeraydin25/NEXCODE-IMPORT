# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    module Throttling
      class RecoveryService
        def initialize(worker_name)
          @worker_name = worker_name
          @worker_klass = worker_name.safe_constantize
        end

        # @return [void]
        def execute
          return if concurrency_limit_service.override_active?(worker_name)

          decision = throttling_decision

          # SidekiqMiddleware::Throttling::Middleware would have / will throttle this, no need to recover this worker
          # in the meantime
          return if decision.needs_throttle

          recover!(decision.reason)

          nil
        end

        private

        attr_reader :worker_name, :worker_klass

        # @param reason [String] why the Decider allows recovery, logged with the limit change
        # @return [void]
        def recover!(reason)
          max = max_limit
          # A pause, or the 0 from a disabled middleware, is not a limit to recover towards; storing it would
          # override the real limit once restored. Keep the worker tracked so recovery resumes then.
          return if max < 0 || !concurrency_limit_middleware_enabled?

          current = current_limit

          # Don't exceed the max limit
          new_limit = [recovery_strategy.concurrency_operator.call(current), max].min
          return if set_current_limit!(limit: new_limit) == 0

          Sidekiq.logger.info(
            message: "Recovering concurrency limit for #{worker_name}",
            recovery_strategy: recovery_strategy.name,
            recovery_reason: reason,
            class: worker_name,
            previous_concurrency_limit: current,
            new_concurrency_limit: new_limit,
            max_concurrency_limit: max
          )

          return unless new_limit == max

          # won't be considered for recovery after this
          Gitlab::SidekiqMiddleware::Throttling::Tracker.new(worker_name).remove_from_throttled_list!

          nil
        end

        # @return [Gitlab::SidekiqMiddleware::Throttling::Decider::Decision]
        def throttling_decision
          Gitlab::SidekiqMiddleware::Throttling::Decider.new(worker_name).execute
        end

        def max_limit
          worker_klass.get_concurrency_limit
        end

        def recovery_strategy
          Gitlab::SidekiqMiddleware::Throttling::Strategy::GradualRecovery
        end

        def current_limit
          concurrency_limit_service.adaptive_limit(worker_name)
        end

        def set_current_limit!(limit:)
          concurrency_limit_service.set_current_limit!(worker_name, limit: limit)
        end

        def concurrency_limit_middleware_enabled?
          Feature.enabled?(:sidekiq_concurrency_limit_middleware, Feature.current_request, type: :ops)
        end

        def concurrency_limit_service
          Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService
        end
      end
    end
  end
end
