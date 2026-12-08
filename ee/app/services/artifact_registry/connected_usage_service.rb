# frozen_string_literal: true

module ArtifactRegistry
  # Reads the Artifact Registry component records of the instance and hands each one whose usage hour started within
  # SEND_WINDOW of the run to the billing events client, on a connected Self-Managed or Dedicated instance.
  class ConnectedUsageService
    include ::Gitlab::Loggable
    include ::Gitlab::Utils::StrongMemoize

    # Billing charges a record only within 12 hours of the start of its usage hour; the last hour covers delivery.
    # Each hourly run sends every in-window record again; billing deduplicates on its event ID, so it bills once.
    SEND_WINDOW = 11.hours
    # The billing pipeline charges a month's last day only until 01:00 UTC on the 1st of the next month.
    MONTH_CUTOFF = 1.hour
    # The Artifact Registry service dates a record when it inserts it, and the record shows only once the insert
    # commits, so a run can page past a record dated just before its start.
    COMMIT_MARGIN = 5.minutes
    FIRST_READ_PERIOD = 90.days

    # @return [ServiceResponse] a success with the run's record counts as payload, an empty success for a skipped
    #   run, or an error once the run has logged why it stopped
    def execute
      return ServiceResponse.success if ::CloudConnector.gitlab_realm_saas?
      return ServiceResponse.success unless ::Feature.enabled?(:artifact_registry_usage_job, :instance)
      return ServiceResponse.success if ::ArtifactRegistry::Configuration.api_url.blank?
      return ServiceResponse.success unless billing_client.emission_enabled?

      unless ::CloudConnector::ServiceAccessToken.active_token_present?
        log_missing_token

        return ServiceResponse.error(message: 'The instance holds no active Cloud Connector token',
          reason: :missing_token)
      end

      started_at = Time.current
      previous_run_started_at = ConnectedUsageBound.last_run_started_at
      read = read_records(since: read_since(started_at, previous_run_started_at), started_at: started_at,
        previous_run_started_at: previous_run_started_at)
      return ServiceResponse.error(message: 'A component records page failed', reason: :page_failed) if read.nil?

      records, records_read, missed_days = read

      ConnectedUsageBound.store!(started_at)

      log_missed_days(missed_days)

      sent_count = send_records(records, previous_run_started_at)

      ServiceResponse.success(payload: {
        records_read: records_read,
        records_in_window: records.size,
        records_sent: sent_count
      })
    end

    private

    # @return [Gitlab::BillingEvents::Client]
    def billing_client
      ::Gitlab::BillingEvents::Client.new
    end
    strong_memoize_attr :billing_client

    # @param started_at [ActiveSupport::TimeWithZone]
    # @param previous_run_started_at [ActiveSupport::TimeWithZone, nil]
    # @return [Date]
    # @note Reading from the last successful run when it is earlier, or from FIRST_READ_PERIOD ago when no run
    #   succeeded, lets the run see the records whose days it has to name.
    def read_since(started_at, previous_run_started_at)
      return (started_at - FIRST_READ_PERIOD).utc.to_date unless previous_run_started_at

      [started_at - SEND_WINDOW, previous_run_started_at].min.utc.to_date
    end

    # @param since [Date]
    # @param started_at [ActiveSupport::TimeWithZone]
    # @param previous_run_started_at [ActiveSupport::TimeWithZone, nil]
    # @return [Array(Array<ArtifactRegistry::ComponentRecord>, Integer, Array<String>), nil] records, records read,
    #   and missed days; nil on a failed page
    # @note Every page is read before any send, so a run that fails on a page sends nothing and moves no bound.
    # @note A record past its window contributes only its day, never itself, to the missed-days warning.
    def read_records(since:, started_at:, previous_run_started_at:)
      records = []
      records_read = 0
      missed_days = Set.new
      client = ::ArtifactRegistry::Client.new
      cursor = nil
      seen = Set.new

      loop do
        page = client.component_records(since: since, cursor: cursor)
        records_read += page.nodes.size
        records.concat(page.nodes.select { |record| in_window?(record, started_at) })
        window_passed = page.nodes.select { |record| window_ended?(record, started_at) }
        missed_days.merge(unread_days(window_passed, previous_run_started_at))
        break if page.next_cursor.blank?

        unless seen.add?(page.next_cursor)
          raise ::ArtifactRegistry::Client::Error, 'Artifact Registry repeated a cursor'
        end

        cursor = page.next_cursor
      end

      [records, records_read, missed_days.sort]
    rescue ::ArtifactRegistry::Client::Error => e
      ::Gitlab::ErrorTracking.log_exception(e, message: 'Artifact Registry usage run stopped on a failed page',
        since: since.iso8601, records_read: records_read)

      nil
    end

    # @param record [ArtifactRegistry::ComponentRecord]
    # @param started_at [ActiveSupport::TimeWithZone]
    # @return [Boolean]
    # @note A record whose usage time does not parse cannot be placed in a window, so it is logged and skipped.
    def in_window?(record, started_at)
      usage_hour = usage_time(record)&.beginning_of_hour

      unless usage_hour
        log_unreadable_usage_time(event_id: record.event_id)

        return false
      end

      usage_hour > started_at - SEND_WINDOW
    end

    # @param record [ArtifactRegistry::ComponentRecord]
    # @param started_at [ActiveSupport::TimeWithZone]
    # @return [Boolean] true when the record's billing window ended by the start of this run
    # @note The window ends SEND_WINDOW after the usage hour starts, or at the month cutoff when that is earlier.
    #   A record whose usage time does not parse is left to {#in_window?}, which logs it.
    def window_ended?(record, started_at)
      usage_hour = usage_time(record)&.beginning_of_hour
      return false unless usage_hour

      month_cutoff = usage_hour.beginning_of_month.next_month + MONTH_CUTOFF

      [usage_hour + SEND_WINDOW, month_cutoff].min <= started_at
    end

    # @param records [Array<ArtifactRegistry::ComponentRecord>] records whose usage time parses
    # @param previous_run_started_at [ActiveSupport::TimeWithZone, nil]
    # @return [Array<String>] each UTC day, as an ISO 8601 date, of the records that no earlier run read
    # @note With no previous successful run, no earlier run read any record.
    def unread_days(records, previous_run_started_at)
      read_until = previous_run_started_at && (previous_run_started_at - COMMIT_MARGIN)

      days = records.filter_map do |record|
        time = usage_time(record)
        next if read_until && time <= read_until

        time.to_date.iso8601
      end

      days.uniq.sort
    end

    # @param record [ArtifactRegistry::ComponentRecord]
    # @return [Time, nil] the record's usage time in UTC, or nil when it does not parse
    def usage_time(record)
      record.usage_at&.to_time&.utc
    end

    # @param records [Array<ArtifactRegistry::ComponentRecord>]
    # @param previous_run_started_at [ActiveSupport::TimeWithZone, nil]
    # @return [Integer] the number of records handed to the client
    # @note The licence is re-read before each send, so the client picks the path from the current licence on
    #   each call: once the licence turns offline, no later send may write the local billing store.
    def send_records(records, previous_run_started_at)
      sent_count = 0

      records.each do |record|
        ::License.reset_current

        unless billing_client.emission_enabled?
          unsent = records.drop(sent_count)
          log_path_change(unsent_count: unsent.size, missed_days: unread_days(unsent, previous_run_started_at))

          break
        end

        billing_client.track_billing_snapshot(
          event_type: record.event_type,
          category: 'artifact_registry',
          unit_of_measure: record.unit_of_measure,
          quantity: record.quantity,
          namespace: nil,
          event_id: record.event_id,
          timestamp: record.usage_at,
          metadata: {
            ar_namespace_id: record.namespace_id,
            feature_qualified_name: record.feature_qualified_name
          }
        )

        sent_count += 1
      end

      sent_count
    end

    # @return [void]
    def log_missing_token
      ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
        message: 'Artifact Registry usage not sent: the instance holds no active Cloud Connector token'
      ))

      nil
    end

    # @param event_id [String, nil]
    # @return [void]
    def log_unreadable_usage_time(event_id:)
      ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
        message: 'Artifact Registry usage record not sent: its usage time does not parse',
        event_id: event_id
      ))

      nil
    end

    # @param missed_days [Array<String>]
    # @return [void]
    def log_missed_days(missed_days)
      return if missed_days.empty?

      ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
        message: 'Artifact Registry usage not billed: no run read the records of these days inside their window',
        missed_days: missed_days
      ))

      nil
    end

    # @param unsent_count [Integer]
    # @param missed_days [Array<String>] the days of the unsent records that no earlier run read
    # @return [void]
    def log_path_change(unsent_count:, missed_days:)
      ::Gitlab::AppLogger.warn(build_structured_payload_labkit(
        message: 'Artifact Registry usage run stopped: the billing path changed to air-gapped during the run',
        unsent_count: unsent_count,
        missed_days: missed_days
      ))

      nil
    end
  end
end
