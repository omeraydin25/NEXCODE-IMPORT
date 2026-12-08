# frozen_string_literal: true

module AuditEvents
  module AiAuditEvents
    # Stores, streams, and logs a batch of unsaved AI audit events.
    class WriteService
      # Raised after the batch was streamed and logged, so the caller can retry the store alone.
      class StoreError < StandardError
        attr_reader :original

        def initialize(original)
          @original = original
          super("#{original.class}: #{original.message}")
        end
      end

      PG_FALLBACK_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_audit_events_pg_fallback_total,
        'AI audit events stored via PostgreSQL fallback instead of ClickHouse'
      )

      # Counts events enqueued to the Redis write buffer (not yet persisted to CH).
      # Direct inserts count in STORED_COUNTER{store="clickhouse"} instead.
      BUFFERED_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_audit_events_buffered_total,
        'AI audit events enqueued to the ClickHouse write buffer (Redis)'
      )

      STORED_COUNTER = Gitlab::Metrics.counter(
        :gitlab_ai_audit_events_stored_total,
        'AI audit events written to PostgreSQL or ClickHouse; a retried job counts them again'
      )

      # @param audit_events [Array<AuditEvents::AiAuditEvent>] unsaved events
      # @param store_only [Boolean] retry the store alone, for a batch a first run already streamed and logged
      # @param continue_on_store_error [Boolean] stream and log the batch even when the store fails, then
      #   raise StoreError. Off by default, so other callers keep failing before streaming, as before.
      # @param direct_clickhouse_insert [Boolean] with ai_audit_events_direct_clickhouse_insert on, insert into
      #   ClickHouse directly instead of the write buffer. The insert slots are sized for ProcessAuditEventsWorker,
      #   so other callers stay on the buffer and its backpressure.
      def initialize(audit_events, store_only: false, continue_on_store_error: false, direct_clickhouse_insert: false)
        @audit_events = audit_events
        @store_only = store_only
        @continue_on_store_error = continue_on_store_error
        @direct_clickhouse_insert = direct_clickhouse_insert
      end

      def execute
        return if audit_events.blank?

        storable_events = audit_events.select { |event| store_event?(event) }
        store_error = store_audit_events(storable_events)
        raise store_error if store_error && !store_only && !continue_on_store_error

        unless store_only
          stream_audit_events
          log_audit_events(storable_events)
        end

        raise StoreError, store_error if store_error

        schedule_compliance_violation_detection(storable_events)
      end

      private

      attr_reader :audit_events, :store_only, :continue_on_store_error, :direct_clickhouse_insert

      # @return [Exception, nil] the store's error when the insert failed
      def store_audit_events(storable_events)
        return if storable_events.empty?
        return store_audit_events_in_clickhouse(storable_events) if ::Gitlab::ClickHouse.globally_enabled_for_analytics?

        ::AuditEvents::AiAuditEvent.bulk_insert!(
          storable_events,
          skip_duplicates: true,
          unique_by: %i[cloud_event_id created_at]
        )

        PG_FALLBACK_COUNTER.increment({}, storable_events.size)
        # skip_duplicates: true means the unique index on (cloud_event_id, created_at)
        # silently ignores duplicates on retry - rows cannot be double-written; this
        # counts persistence attempts rather than guaranteed new rows.
        STORED_COUNTER.increment({ store: :postgresql }, storable_events.size)

        nil
      rescue ActiveRecord::ActiveRecordError => e
        e
      rescue StandardError => e
        # With the opt-in, an unexpected error is a store failure too, so it can't skip streaming and logging.
        raise unless continue_on_store_error

        e
      end

      def store_audit_events_in_clickhouse(storable_events)
        # Per-job actor, so the flag can roll out by percentage of jobs rather than all at once.
        if direct_clickhouse_insert &&
            Feature.enabled?(:ai_audit_events_direct_clickhouse_insert, Feature.current_request)
          stored = ::AuditEvents::AiAuditEvents::ClickHouseIngest.insert(storable_events)
          STORED_COUNTER.increment({ store: :clickhouse }, stored)
        else
          buffered = storable_events.count(&:store_to_clickhouse)
          BUFFERED_COUNTER.increment({}, buffered)
        end

        nil
      rescue *::AuditEvents::AiAuditEvents::ClickHouseIngest::INSERT_ERRORS => e
        e
      end

      def store_event?(audit_event)
        storage_decisions[[audit_event.project_id, audit_event.namespace_id]]
      end

      # Events in a batch share a workflow, so this resolves at most once per scope.
      def storage_decisions
        @storage_decisions ||= Hash.new do |decisions, (project_id, namespace_id)|
          decisions[[project_id, namespace_id]] = storage_enabled?(project_id, namespace_id)
        end
      end

      def storage_enabled?(project_id, namespace_id)
        ::AuditEvents::AiAuditEvents::Settings.storage_enabled?(storage_resource(project_id, namespace_id))
      end

      def storage_resource(project_id, namespace_id)
        if project_id
          Project.find_by_id(project_id)
        elsif namespace_id
          Namespace.find_by_id(namespace_id)
        end
      end

      def stream_audit_events
        ::AuditEvents::AiAuditEvents::Streamer.stream(audit_events)
      end

      # @note Runs only once the events are stored, so a violation always points at an event someone can
      #   open. Detection is a side effect and must never fail the write that triggered it.
      def schedule_compliance_violation_detection(storable_events)
        return if storable_events.empty?

        ::AuditEvents::AiAuditEvents::ComplianceViolationScheduler.new(storable_events).execute
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e)
      end

      def log_audit_events(storable_events)
        logger = ::Gitlab::AuditJsonLogger.build

        storable_events.each do |audit_event|
          logger.info(
            event_name: audit_event.event_name,
            cloud_event_id: audit_event.cloud_event_id,
            author_id: audit_event.author_id,
            Labkit::Fields::REMOTE_IP => audit_event.ip_address.to_s,
            workflow_id: audit_event.workflow_id,
            project_id: audit_event.project_id,
            namespace_id: audit_event.namespace_id,
            details: audit_event.details,
            created_at: audit_event.created_at&.iso8601
          )
        end
      end
    end
  end
end
