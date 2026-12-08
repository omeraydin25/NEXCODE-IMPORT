# frozen_string_literal: true

module AuditEvents
  module AiAuditEvents
    # Inserts AI audit events into ClickHouse behind a circuit breaker and a cap on concurrent
    # inserts. With ClickHouse down, jobs fail in milliseconds instead of holding a Sidekiq thread
    # for the HTTP timeouts, and `available?` reports whether the circuit is open.
    module ClickHouseIngest
      CIRCUIT_NAME = 'ai_audit_events_clickhouse_insert'
      # Opens after 10 inserts in a minute with half of them failing, stays open for a minute.
      # Circuitbox wants sleep_window >= time_window, or the error rate survives the sleep.
      CIRCUIT_OPTIONS = {
        exceptions: [::ClickHouse::Client::DatabaseError, *::Gitlab::HTTP::HTTP_ERRORS],
        volume_threshold: 10,
        error_threshold: 50,
        sleep_window: 60,
        time_window: 60
      }.freeze

      # Each insert holds a ClickHouse connection until its async insert flushes, so the cap counts
      # inserts across all pods rather than worker jobs, most of which store nothing.
      MAX_CONCURRENT_INSERTS = 20
      # Longer than an insert can take (Gitlab::HTTP opens in 10 s, writes in 30 s, reads in 20 s),
      # so only the slot of a job that died expires.
      SLOT_TTL = 120
      SLOT_ATTEMPTS = 5
      SLOT_RETRY_DELAY = 0.2
      SLOTS_KEY = 'ai_audit_events:clickhouse_insert_slots'
      ACQUIRE_SLOT_SCRIPT = ::Labkit::Redis::Script.new(<<~LUA)
        redis.call('zremrangebyscore', KEYS[1], '-inf', tonumber(ARGV[2]) - tonumber(ARGV[3]))
        if redis.call('zcard', KEYS[1]) >= tonumber(ARGV[4]) then return 0 end
        redis.call('zadd', KEYS[1], ARGV[2], ARGV[1])
        redis.call('expire', KEYS[1], ARGV[3])
        return 1
      LUA

      ThrottledError = Class.new(StandardError)
      # Raised before anything is sent to ClickHouse, so callers retry them later instead of reporting them.
      BACKOFF_ERRORS = [Circuitbox::OpenCircuitError, ThrottledError].freeze
      # Everything `insert` raises for a ClickHouse problem, including the open circuit and a full cap.
      INSERT_ERRORS = [*CIRCUIT_OPTIONS[:exceptions], *BACKOFF_ERRORS].freeze
      DURATION_BUCKETS = [0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30].freeze

      class << self
        # @param audit_events [Array<AuditEvents::AiAuditEvent>] unsaved events to insert
        # @return [Integer] rows sent to ClickHouse
        # @raise [Circuitbox::OpenCircuitError] while the circuit is open; nothing is sent
        # @raise [ThrottledError] while every insert slot stays taken; nothing is sent
        # @raise [ClickHouse::Client::DatabaseError, *Gitlab::HTTP::HTTP_ERRORS] the insert's own error
        def insert(audit_events)
          started_at = ::Gitlab::Metrics::System.monotonic_time
          result = nil

          rows = ::Gitlab::CircuitBreaker.run_with_circuit(CIRCUIT_NAME, CIRCUIT_OPTIONS, exception: true) do
            with_insert_slot { ::AuditEvents::AiAuditEvent.bulk_store_to_clickhouse(audit_events) }
          end

          result = :success
          rows
        rescue ThrottledError
          result = :throttled
          raise
        rescue Circuitbox::OpenCircuitError
          result = :circuit_open
          raise
        rescue Circuitbox::ServiceFailureError => e
          result = :error
          raise e.original
        ensure
          # Only ClickHouse outcomes are recorded; an untracked exception is a job failure, not an insert result.
          if result
            insert_duration_histogram.observe(
              { result: result }, ::Gitlab::Metrics::System.monotonic_time - started_at
            )
          end
        end

        def available?
          !Circuitbox.circuit(CIRCUIT_NAME, CIRCUIT_OPTIONS).open?
        end

        # @note Built inside a method: a class-body metric is evaluated at constantize time and
        #   breaks server_metrics_spec.
        # @return [Prometheus::Client::Histogram]
        def insert_duration_histogram
          ::Gitlab::Metrics.histogram(
            :gitlab_ai_audit_events_clickhouse_insert_duration_seconds,
            'Duration of direct AI audit event inserts into ClickHouse, CSV building included, by result',
            {},
            DURATION_BUCKETS
          )
        end

        private

        def with_insert_slot
          token = SecureRandom.uuid
          acquired = SLOT_ATTEMPTS.times.any? do |attempt|
            sleep(SLOT_RETRY_DELAY) if attempt > 0
            acquire_slot(token)
          end
          raise ThrottledError, "all #{MAX_CONCURRENT_INSERTS} ClickHouse insert slots are taken" unless acquired

          yield
        ensure
          release_slot(token) if acquired
        end

        # @note A Redis error lets the insert through, as the circuit breaker's store does, so a problem
        #   with the rate-limiting Redis can't stop audit storage.
        # @param token [String] unique holder id of this insert
        # @return [Boolean] true when a slot is held or Redis failed
        def acquire_slot(token)
          acquired = ::Gitlab::Redis::RateLimiting.with_suppressed_errors do |redis|
            ACQUIRE_SLOT_SCRIPT.eval(
              redis, keys: [SLOTS_KEY], argv: [token, Time.current.to_f, SLOT_TTL, MAX_CONCURRENT_INSERTS]
            )
          end

          acquired.nil? || acquired == 1
        end

        def release_slot(token)
          ::Gitlab::Redis::RateLimiting.with_suppressed_errors { |redis| redis.zrem(SLOTS_KEY, token) }
        end
      end
    end
  end
end
