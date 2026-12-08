# frozen_string_literal: true

module Gitlab
  module Metrics
    module Samplers
      class PgbouncerSaturationSampler < BaseSampler
        DEFAULT_SAMPLING_INTERVAL_SECONDS = 30

        # The lease and the stop and normal verdicts last this many intervals, so they outlive the
        # longest sleep between passes (BaseSampler adds up to half an interval) whatever the
        # interval is set to.
        PASSES_KEPT = 3
        # A stop survives a no-signal gap this many intervals. One lease handover can take
        # 2 * PASSES_KEPT (a sleep, the lease, a sleep); the extra interval covers pass time, and
        # the bound stays short enough that an outage cannot leave a stop stale.
        STOP_CARRY_PASSES = (2 * PASSES_KEPT) + 1
        LEASE_KEY = 'gitlab/metrics/samplers/pgbouncer_saturation_sampler'
        ACTIVITY_SAMPLES = Gitlab::SidekiqMiddleware::Throttling::Decider::MIN_STAT_ACTIVITY_SAMPLES

        # @note One pass per call: a loop here would keep the Rails executor that BaseSampler
        #   wraps around each call open for the whole lease, holding its connections.
        # @return [void]
        def sample
          return reset_metrics unless evaluator_enabled? && configured? && hold_lease?

          let_lease_expire unless evaluate_pools

          nil
        rescue StandardError => e
          # BaseSampler stops its thread for good on any error that escapes.
          Gitlab::ErrorTracking.track_exception(e)

          nil
        end

        private

        # @note Releases the lease on shutdown, so a deploy does not leave the pools without a
        #   verdict until the lease expires.
        # @return [void]
        def stop_working
          super

          lease.cancel if @holding_lease

          nil
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e)

          nil
        end

        # @note One process fleet-wide holds the lease, so each pool costs one metrics query per
        #   pass however many Sidekiq processes run.
        # @return [Boolean] whether this process holds the lease after the call
        def hold_lease?
          @holding_lease = Gitlab::ExclusiveLease.skipping_transaction_check do
            lease.renew || lease.try_obtain.present?
          end
        end

        # @note A holder that cannot reach the metrics backend would otherwise keep the lease and
        #   write no signal for every pool until it restarts. Cancelling would hand a fleet-wide
        #   outage to the next process at once, so the lease runs out instead: one try per lease,
        #   at the cost of no signal for up to one lease after a single failed pass.
        # @return [void]
        def let_lease_expire
          # A new lease object gets a new uuid, so this process can neither renew the old lease
          # nor take it again before it expires.
          @lease = nil
          @holding_lease = false

          nil
        end

        # @return [Gitlab::ExclusiveLease]
        def lease
          @lease ||= Gitlab::ExclusiveLease.new(LEASE_KEY, timeout: kept_for)
        end

        # @return [Integer] seconds the lease and each verdict last
        def kept_for
          PASSES_KEPT * interval
        end

        # @return [Integer] seconds a stop is carried through no signal
        def stop_carried_for
          STOP_CARRY_PASSES * interval
        end

        # @param connection_name [Symbol]
        # @param pool [String]
        # @return [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        def previous_verdict(connection_name, pool)
          verdict_class.read(connection_name, pool).without_stop_confirmed_before(Time.current.to_i - stop_carried_for)
        end

        # @note A no-signal verdict that carries a stop outlives one lease handover; it never
        #   throttles, so the longer TTL is safe.
        # @param verdict [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @return [Integer]
        def ttl_for(verdict)
          verdict.carries_stop? ? stop_carried_for : kept_for
        end

        # @return [Boolean]
        def evaluator_enabled?
          Feature.enabled?(:sidekiq_throttling_pgbouncer_evaluator, :instance)
        end

        # @return [Boolean]
        def configured?
          indicator_class.client_configured? && pools_by_connection.values.any?(&:present?)
        end

        # @note After the metrics backend fails to answer, the remaining pools are not queried in
        #   this pass, so an unreachable backend costs one pool's timeouts, not every pool's.
        # @return [Boolean] false when the metrics backend failed to answer
        def evaluate_pools
          activity = Hash.new { |cache, key| cache[key] = read_activity(*key) }
          backend_failed = false

          pools_by_connection.each do |connection, pools|
            pools.each do |pool|
              if backend_failed
                record_no_signal(connection.load_balancer.name, pool, 'metrics backend failed earlier in this pass')
              else
                backend_failed = !evaluate_pool(connection, pool, activity)
              end
            end
          end

          !backend_failed
        end

        # @param connection [Gitlab::Database::LoadBalancing::ConnectionProxy]
        # @param pool [String] PgBouncer database name
        # @param activity [Hash{Array => Hash}] activity samples read so far in this pass
        # @return [Boolean] false when the metrics backend failed to answer
        def evaluate_pool(connection, pool, activity)
          connection_name = connection.load_balancer.name
          previous = previous_verdict(connection_name, pool)
          verdict = attributed(connection_name, pool, previous,
            verdict_class.from_signal(evaluate_signal(connection, pool, previous)), activity)

          verdict_class.write(connection_name, pool, verdict, ttl: ttl_for(verdict))
          log_change(connection_name, pool, previous, verdict)
          report_verdict(connection_name, pool, verdict)

          true
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e, database: connection_name.to_s, pool: pool)
          record_no_signal(connection_name, pool, "unexpected error: #{e.class}")

          !backend_unavailable?(e)
        end

        # @note A QueryError (HTTP 400) or a 422 is the backend rejecting one pool's query, so only
        #   that pool loses its verdict; the other pools are still queried.
        # @param error [StandardError]
        # @return [Boolean]
        def backend_unavailable?(error)
          return true if error.is_a?(Gitlab::PrometheusClient::ConnectionError)

          error.is_a?(Gitlab::PrometheusClient::UnexpectedResponseError) && !query_unprocessable?(error)
        end

        # @note The client puts the HTTP status first in the message. Prometheus answers 422 when a
        #   query parses but cannot run; other 4xx codes, such as auth failures, hit every pool.
        # @param error [Gitlab::PrometheusClient::UnexpectedResponseError]
        # @return [Boolean]
        def query_unprocessable?(error)
          error.message.start_with?('422 ')
        end

        # @param connection [Gitlab::Database::LoadBalancing::ConnectionProxy]
        # @param pool [String]
        # @param previous [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @return [Gitlab::Database::HealthStatus::Signals::Base]
        def evaluate_signal(connection, pool, previous)
          context = Gitlab::Database::HealthStatus::Context.new(self, connection, [])

          indicator_class.new(context, pool: pool, stopped: previous.in_stop?).evaluate
        end

        # @note A stop interrupted by a short no-signal gap keeps its start time, so one long stop
        #   is not reported as two short ones.
        # @param connection_name [Symbol]
        # @param pool [String]
        # @param previous [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @param verdict [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @param activity [Hash{Array => Hash}]
        # @return [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        def attributed(connection_name, pool, previous, verdict, activity)
          return verdict if verdict.status == verdict_class::NORMAL
          return verdict_class.no_signal(verdict.reason, interrupted: previous) unless verdict.stop?

          now = Time.current.to_i
          stopped_at = previous.stopped_at || now
          unless shadow_enabled?
            return verdict_class.new(verdict.status, verdict.reason, stopped_at: stopped_at, stop_confirmed_at: now)
          end

          verdict_class.new(verdict.status, verdict.reason,
            leaders: leaders(activity[[connection_name, ACTIVITY_SAMPLES]][pool]),
            leaders_last_sample: leaders(activity[[connection_name, 1]][pool]),
            stopped_at: stopped_at, stop_confirmed_at: now)
        end

        # @note Ties all count, as in the throttling decider.
        # @param counts [Hash{String => Integer}, nil] non-idle connections per worker on one pool
        # @return [Array<String>] worker class names
        def leaders(counts)
          max = counts&.values&.max.to_i
          return [] unless max > 0

          counts.select { |_worker, count| count == max }.keys.sort
        end

        # @note A failed read is cached for the pass as no samples, so the pool keeps its stop
        #   verdict without leaders and the error is tracked once.
        # @param connection_name [Symbol]
        # @param samples [Integer]
        # @return [Hash{String => Hash{String => Integer}}] non-idle connections per pool and worker
        def read_activity(connection_name, samples)
          Gitlab::Database::StatActivity.new(connection_name).non_idle_connections_by_db(samples)
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e, database: connection_name.to_s)

          {}
        end

        # @return [Boolean]
        def shadow_enabled?
          Feature.enabled?(:sidekiq_throttling_pgbouncer_shadow, :instance)
        end

        # @note Overwrites a stored stop at once, so readers never keep throttling on a verdict
        #   the evaluator could not confirm.
        # @param connection_name [Symbol]
        # @param pool [String]
        # @param reason [String]
        # @return [void]
        def record_no_signal(connection_name, pool, reason)
          verdict = verdict_class.no_signal(reason, interrupted: interrupted_verdict(connection_name, pool))

          report_verdict(connection_name, pool, verdict)
          verdict_class.write(connection_name, pool, verdict, ttl: ttl_for(verdict))

          nil
        rescue StandardError => e
          Gitlab::ErrorTracking.track_exception(e, database: connection_name.to_s, pool: pool)

          nil
        end

        # @note The no signal verdict must still be written when this read fails, so the error is
        #   left to the write that follows.
        # @param connection_name [Symbol]
        # @param pool [String]
        # @return [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict, nil]
        def interrupted_verdict(connection_name, pool)
          previous_verdict(connection_name, pool)
        rescue StandardError
          nil
        end

        # @return [Hash{Gitlab::Database::LoadBalancing::ConnectionProxy => Array<String>}]
        def pools_by_connection
          Gitlab::Database::LoadBalancing.base_models.to_h do |model|
            connection = model.connection

            [connection, indicator_class.configured_pools(connection.load_balancer.name)]
          end
        end

        # @param connection_name [Symbol]
        # @param pool [String]
        # @param previous [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @param verdict [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @return [void]
        def log_change(connection_name, pool, previous, verdict)
          status_unchanged = previous.status == verdict.status
          return if status_unchanged && previous.leaders == verdict.leaders

          payload = {
            ::Labkit::Fields::CLASS_NAME => self.class.name,
            message: status_unchanged ? 'PgBouncer pool leaders changed' : 'PgBouncer pool verdict changed',
            database: connection_name.to_s,
            pool: pool,
            previous_status: previous.status,
            status: verdict.status,
            signal_reason: verdict.reason,
            leaders: verdict.leaders,
            leaders_last_sample: verdict.leaders_last_sample
          }
          payload[:stop_duration_s] = Time.current.to_f - previous.stopped_at if recovered?(previous, verdict)

          Gitlab::AppJsonLogger.info(payload)

          nil
        end

        # @param previous [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @param verdict [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @return [Boolean]
        def recovered?(previous, verdict)
          previous.stopped_at.present? && verdict.status == verdict_class::NORMAL
        end

        # @param connection_name [Symbol, nil]
        # @param pool [String]
        # @param verdict [Gitlab::SidekiqMiddleware::Throttling::PoolVerdict]
        # @return [void]
        def report_verdict(connection_name, pool, verdict)
          (@reported ||= Set.new) << [connection_name, pool]

          verdict_metric.set({ database: connection_name.to_s, pool: pool }, verdict.gauge_value)

          nil
        end

        # @note The gauge keeps one series per process, so a process that stops evaluating marks
        #   its own series as no signal; otherwise its last stop would stay visible.
        # @return [void]
        def reset_metrics
          @reported.to_a.each do |connection_name, pool|
            report_verdict(connection_name, pool, verdict_class.no_signal('evaluator stopped'))
          end

          nil
        end

        # @return [Prometheus::Client::Gauge, Gitlab::Metrics::NullMetric]
        def verdict_metric
          @verdict_metric ||= Gitlab::Metrics.gauge(:sidekiq_throttling_pool_verdict,
            'PgBouncer pool saturation verdict for Sidekiq throttling: 1 stop, 0 normal, -1 no signal.')
        end

        # @return [Class]
        def indicator_class
          Gitlab::Database::HealthStatus::Indicators::PgbouncerSaturation
        end

        # @return [Class]
        def verdict_class
          Gitlab::SidekiqMiddleware::Throttling::PoolVerdict
        end
      end
    end
  end
end
