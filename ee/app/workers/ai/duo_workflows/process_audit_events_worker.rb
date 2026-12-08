# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class ProcessAuditEventsWorker
      include ApplicationWorker

      # Retries are safe: PostgreSQL inserts use `skip_duplicates: true`, and ClickHouse
      # collapses rows with the same sort key (`id` = `cloud_event_id`) at merge time.
      # Until a merge, reads without FINAL or GROUP BY (Service Ping metrics) count duplicates.
      idempotent!
      data_consistency :sticky
      feature_category :audit_events
      urgency :low
      worker_has_external_dependencies! # ClickHouse inserts, with the flag on
      defer_on_database_health_signal :gitlab_main, [:ai_audit_events]

      # Any failure retries at 30, 60 and 120 s, then the exhausted block below drops and counts
      # the batch; `dead: false` keeps it out of the dead set. A longer window, or the dead set,
      # would park every failing payload in the shard's Redis, the growth this worker exists to avoid.
      RETRY_DELAYS = [30, 60, 120].freeze
      sidekiq_options retry: RETRY_DELAYS.size, dead: false
      sidekiq_retry_in { |count, _exception| RETRY_DELAYS[count] || RETRY_DELAYS.last }

      # Not a ClickHouseWorker: its pause_control parks paused jobs, with their args,
      # in Redis SharedState, which is the unbounded growth this worker avoids.
      tags :clickhouse

      # Store-only retries fail this way by design while the circuit is open or every insert slot is
      # taken, so as a RetryError they stay out of Sentry and the execution SLI. Each insert failure
      # still reaches Sentry via the circuit notifier.
      StoreBackoffRetryError = Class.new(::Gitlab::SidekiqMiddleware::RetryError)

      sidekiq_retries_exhausted do |job, exception|
        compressor = ::Gitlab::SidekiqMiddleware::SizeLimiter::Compressor
        # Sidekiq passes the raw retry payload here, so a large batch still has compressed args.
        args = compressor.compressed?(job) ? compressor.decompress(job.deep_dup) : job['args']
        event_count = Array.wrap(args.first).size
        # A store-only job's batch was streamed and logged by its first run; only the stored copy is lost.
        store_only = args[1].is_a?(Hash) && args[1]['store_only'] == true

        Gitlab::AppLogger.error(
          ::Labkit::Fields::CLASS_NAME => name,
          ::Labkit::Fields::LOG_MESSAGE => 'AI audit events dropped: retries exhausted',
          ::Labkit::Fields::ERROR_TYPE => exception&.class&.name,
          event_count: event_count,
          store_only: store_only
        )

        ::Ai::DuoWorkflows::IngestAuditEventsService::DROPPED_COUNTER
          .increment({ reason: store_only ? :store_retries_exhausted : :retries_exhausted }, event_count)
      end

      # @param serialized_events [Array<Hash>] Array of AR attribute hashes for unsaved
      #   AuditEvents::AiAuditEvent objects, produced by the service before enqueuing.
      # @param options [Hash] `'store_only' => true` retries the store for a batch that a first
      #   run already streamed and logged.
      def perform(serialized_events, options = {})
        return if serialized_events.blank?

        audit_events = serialized_events.map { |attrs| ::AuditEvents::AiAuditEvent.new(attrs) }
        store_only = options['store_only'] == true
        log_extra_metadata_on_done(:ai_audit_events_count, audit_events.size)
        log_extra_metadata_on_done(:store_only, store_only)

        ::AuditEvents::AiAuditEvents::WriteService
          .new(audit_events, store_only: store_only, continue_on_store_error: true, direct_clickhouse_insert: true)
          .execute
      rescue ::AuditEvents::AiAuditEvents::WriteService::StoreError => e
        # A store-only job lets Sidekiq retry it; exhaustion drops and counts the batch above.
        raise StoreBackoffRetryError, e.message if store_only && backoff_error?(e.original)
        raise e.original if store_only

        # The batch is streamed and logged, so retry the store alone rather than the whole job.
        log_extra_metadata_on_done(:store_error_class, e.original.class.name)
        self.class.perform_in(RETRY_DELAYS.first, serialized_events, { 'store_only' => true })
      end

      private

      def backoff_error?(error)
        ::AuditEvents::AiAuditEvents::ClickHouseIngest::BACKOFF_ERRORS.any? { |klass| error.is_a?(klass) }
      end
    end
  end
end
