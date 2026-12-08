# frozen_string_literal: true

module ArtifactRegistry
  # Writes each completed UTC day of the instance's Artifact Registry component records to the local billing store
  # as one figure, on a Self-Managed instance whose licence is offline or legacy, for the offline usage export.
  class AirGappedUsageService
    include ::Gitlab::Loggable
    include ::Gitlab::Utils::StrongMemoize

    # How far back a run reads, so a day the store missed is written by a later run.
    READ_DAYS = 90

    # @note A skipped run returns an empty success, and a run that writes days returns their counts as the
    #   payload.
    def execute
      return ServiceResponse.success if ::CloudConnector.gitlab_realm_saas?
      return ServiceResponse.success unless ::Feature.enabled?(:artifact_registry_usage_job, :instance)
      return ServiceResponse.success if ::ArtifactRegistry::Configuration.api_url.blank?
      return ServiceResponse.success if billing_client.emission_enabled?

      today = Time.current.utc.to_date
      bound = ConnectedUsageBound.last_run_started_at
      figures = read_figures(since: today - READ_DAYS, today: today, bound: bound)
      return ServiceResponse.error(message: 'A component records page failed', reason: :page_failed) if figures.nil?

      counts = write_days(figures)
      return ServiceResponse.success(payload: counts) if counts[:days_failed] == 0

      ServiceResponse.error(message: 'The local billing store does not hold every day of the run',
        reason: :day_failed, payload: counts)
    end

    private

    def billing_client
      ::Gitlab::BillingEvents::Client.new
    end
    strong_memoize_attr :billing_client

    # @note The bound is the start time of the last successful connected run. Every page is read before any
    #   write, so a run that fails on a page writes nothing and the method returns nil. A day on or before the
    #   bound's day may have been sent while the instance was connected, so it is never written.
    def read_figures(since:, today:, bound:)
      figures = Hash.new(0)
      bound_day = bound&.utc&.to_date
      bound_day_missed = false

      each_record(since: since) do |record|
        day = record_day(record)
        bound_day_missed ||= day == bound_day && used_after?(record, bound)
        next if day >= today || (bound_day && day <= bound_day)

        figures[[day, record.event_type, record.feature_qualified_name, record.unit_of_measure]] += record.quantity
      end

      log_bound_day_missed(bound_day) if bound_day_missed

      figures
    rescue ::ArtifactRegistry::Client::Error => e
      ::Gitlab::ErrorTracking.log_exception(e,
        message: 'Artifact Registry air-gapped usage run stopped on a failed page', since: since.iso8601)

      nil
    end

    # @raise [ArtifactRegistry::Client::Error] when the record has no readable day or quantity
    # @note A record the run cannot add to a day would leave that day's figure short, so it fails the run.
    def record_day(record)
      day = record.period_start&.to_time&.utc&.to_date
      return day if day && record.quantity.is_a?(Integer)

      raise ::ArtifactRegistry::Client::Error, 'Artifact Registry returned a record with no readable day or quantity'
    end

    def used_after?(record, time)
      usage_at = record.usage_at

      usage_at.present? && usage_at.to_time > time
    end

    # @yieldparam record [ArtifactRegistry::ComponentRecord]
    def each_record(since:)
      client = ::ArtifactRegistry::Client.new
      cursor = nil
      seen = Set.new

      loop do
        page = client.component_records(since: since, cursor: cursor)
        page.nodes.each { |record| yield record }
        break if page.next_cursor.blank?

        unless seen.add?(page.next_cursor)
          raise ::ArtifactRegistry::Client::Error, 'Artifact Registry repeated a cursor'
        end

        cursor = page.next_cursor
      end

      nil
    end

    # @note The licence is re-read before each write, so the client picks the path from the current licence on
    #   each call: once the licence turns online, no later call may send a day as an event.
    def write_days(figures)
      counts = { days_to_write: figures.size, days_written: 0, days_unchanged: 0, days_failed: 0 }

      figures.sort_by { |key, _quantity| key.first }.each do |(day, event_type, name, unit), quantity|
        ::License.reset_current

        if billing_client.emission_enabled?
          log_path_change(unwritten_count: figures.size - counts[:days_written] - counts[:days_unchanged] -
            counts[:days_failed])

          break
        end

        result = write_day(day: day, event_type: event_type, feature_qualified_name: name, unit_of_measure: unit,
          quantity: quantity)
        counts[:"days_#{result}"] += 1
      end

      counts
    end

    # @note The client logs and swallows a failed write, so the read-back inside the day's transaction is the
    #   only check that catches it, and a day the store does not hold as written is rolled back.
    # @note A day the store already holds at this quantity is left alone, so a rewrite of that day changes
    #   nothing: it sends no snapshot, and the row keeps its event count and its update time. The run counts
    #   that day as unchanged.
    def write_day(day:, event_type:, feature_qualified_name:, unit_of_measure:, quantity:)
      stored_quantity = ::Utilization::BillableUsage::DailyNamespaceAggregate.instance_quantity_for(
        usage_date: day, event_type: event_type, feature_qualified_name: feature_qualified_name
      )

      return :unchanged if stored_quantity == quantity

      written = false

      ::Utilization::BillableUsage::DailyNamespaceAggregate.transaction do
        billing_client.track_billing_snapshot(
          event_type: event_type,
          category: 'artifact_registry',
          unit_of_measure: unit_of_measure,
          quantity: quantity,
          namespace: nil,
          # The store keeps no event ID, but the client takes no call without one.
          idempotency_key: "artifact_registry_air_gapped_usage:#{feature_qualified_name}:#{day.iso8601}",
          timestamp: day.in_time_zone('UTC'),
          metadata: { feature_qualified_name: feature_qualified_name }
        )

        written_quantity = ::Utilization::BillableUsage::DailyNamespaceAggregate.instance_quantity_for(
          usage_date: day, event_type: event_type, feature_qualified_name: feature_qualified_name
        )
        written = written_quantity == quantity

        unless written
          log_day_failed(day: day, quantity: quantity, stored_quantity: written_quantity)

          raise ActiveRecord::Rollback
        end
      end

      written ? :written : :failed
    rescue ActiveRecord::ActiveRecordError => e
      ::Gitlab::ErrorTracking.track_exception(e,
        message: 'Artifact Registry usage day not written: a database error', usage_date: day.iso8601)

      :failed
    end

    def log_bound_day_missed(bound_day)
      ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
        message: 'Artifact Registry usage day not billed: it holds a record after the last successful ' \
          'connected run, and the air-gapped run never writes that day',
        usage_date: bound_day.iso8601
      ))

      nil
    end

    def log_day_failed(day:, quantity:, stored_quantity:)
      ::Gitlab::AppLogger.error(build_structured_payload_labkit(
        message: 'Artifact Registry usage day rolled back: the local billing store does not hold its figure',
        usage_date: day.iso8601,
        quantity: quantity,
        stored_quantity: stored_quantity&.to_i
      ))

      nil
    end

    def log_path_change(unwritten_count:)
      ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
        message: 'Artifact Registry usage run stopped: the billing path changed to connected during the run',
        unwritten_count: unwritten_count
      ))

      nil
    end
  end
end
