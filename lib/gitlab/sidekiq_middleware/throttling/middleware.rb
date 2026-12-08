# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    module Throttling
      class Middleware
        include ExclusiveLeaseGuard

        LEASE_TIMEOUT = 5

        def initialize(worker)
          @worker_class = worker.is_a?(Class) ? worker : worker.class
          @worker_name = worker_class.name
          @tracker = Gitlab::SidekiqMiddleware::Throttling::Tracker.new(worker_name)
        end

        # @yield runs the job
        # @return [Object] the block's result
        def perform
          return yield if Feature.disabled?(:sidekiq_throttling_middleware, :instance, type: :worker)

          # TODO: Will be moved out to read from Redis. See https://gitlab.com/gitlab-com/gl-infra/data-access/durability/team/-/issues/221
          if Feature.enabled?(
            :"disable_sidekiq_throttling_middleware_#{worker_class.name}", # rubocop:disable Gitlab/FeatureFlagKeyDynamic -- need to check against worker name
            Feature.current_request,
            type: :worker,
            default_enabled_if_undefined: false
          )
            return yield
          end

          try_obtain_lease do
            next if concurrency_limit_service.override_active?(worker_name)
            next if already_throttled?

            decision = throttling_decision
            log_pool_saturation_shadow(decision)
            next unless decision.needs_throttle

            throttle!(decision)
          end

          yield
        end

        private

        attr_reader :worker_class, :worker_name, :decisions, :tracker

        def lease_key
          "#{self.class.name.underscore}:#{worker_name.underscore}"
        end

        def lease_timeout
          LEASE_TIMEOUT
        end

        def lease_release?
          false
        end

        def lease_taken_log_level
          :info
        end

        def throttling_decision
          Gitlab::SidekiqMiddleware::Throttling::Decider.new(worker_name).execute
        end

        # @note Runs inside the job's middleware, so an error is tracked instead of failing the job.
        # @param decision [Gitlab::SidekiqMiddleware::Throttling::Decider::Decision]
        # @return [void]
        def log_pool_saturation_shadow(decision)
          return unless Feature.enabled?(:sidekiq_throttling_pgbouncer_shadow, :instance)

          PoolSaturation.leading_stopped_pools(worker_name).each do |match|
            verdict = match.verdict

            Sidekiq.logger.info(
              ::Labkit::Fields::CLASS_NAME => worker_name,
              message: 'Sidekiq worker would be throttled by PgBouncer pool saturation',
              database: match.connection_name.to_s,
              pool: match.pool,
              signal_reason: verdict.reason,
              leaders: verdict.leaders,
              leaders_last_sample: verdict.leaders_last_sample,
              stopped_at: verdict.stopped_at,
              db_duration_throttle: decision.needs_throttle
            )
          end

          nil
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e, worker: worker_name)

          nil
        end

        # @param decision [Gitlab::SidekiqMiddleware::Throttling::Decider::Decision]
        # @return [void]
        def throttle!(decision)
          strategy = decision.strategy
          current = current_limit

          # limit 0 means no throttling in place, throttling will set the new limit to 1,
          # causing the floodgate to close immediately.
          return if current == 0

          new_limit = strategy.concurrency_operator.call(current)
          return if set_current_limit!(limit: new_limit) == 0

          Sidekiq.logger.info(
            class: worker_name,
            throttling_decision: strategy.name,
            throttling_reason: decision.reason,
            previous_concurrency_limit: current,
            new_concurrency_limit: new_limit,
            message: "#{worker_name} is throttled with strategy #{strategy.name}." \
          )

          tracker.record
          throttling_counter.increment({
            worker: worker_name,
            strategy: strategy.name,
            reason: decision.reason,
            feature_category: worker_class.get_feature_category
          })

          nil
        end

        def current_limit
          concurrency_limit_service.adaptive_limit(worker_name)
        end

        def set_current_limit!(limit:)
          concurrency_limit_service.set_current_limit!(worker_name, limit: limit)
        end

        def concurrency_limit_service
          Gitlab::SidekiqMiddleware::ConcurrencyLimit::ConcurrencyLimitService
        end

        def already_throttled?
          tracker.currently_throttled?
        end

        def throttling_counter
          @throttling_counter ||= ::Gitlab::Metrics.counter(:sidekiq_throttling_events_total,
            'Total number of sidekiq throttling events')
        end
      end
    end
  end
end
