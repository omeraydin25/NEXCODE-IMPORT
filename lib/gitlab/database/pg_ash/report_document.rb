# frozen_string_literal: true

module Gitlab
  module Database
    module PgAsh
      # Builds one self-describing document of the active session history in a
      # time range, for the report Rake task: what the Database diagnostics tab
      # shows, plus what a reader needs to judge the data without the instance.
      class ReportDocument
        SCHEMA_VERSION = 1

        # The queries behind a wait event type come from raw samples, which pg_ash
        # keeps for one to two days, so the document keeps them for the busiest minutes.
        # Each wait event type is one read of raw samples, whose cost grows with the minutes read.
        BUSIEST_PERIOD_MINUTES = 2
        BUSIEST_PERIOD_WAIT_EVENT_TYPES = 3

        # The minute rollup job runs every minute, so an older end means it or sampling stopped.
        STALE_AFTER = 10.minutes

        STATUS_METRICS = %w[
          sample_interval last_sample_ts missed_samples skipped_samples insert_errors consecutive_rotate_failures
          raw_retention_start rollup_1m_oldest rollup_1m_newest last_rollup_1m_ts
        ].freeze

        TIME_ZONE = /(Z|[+-]\d{2}:?\d{2})\z/i

        # The time range starts at or after the end of what the report can read: the newest minute
        # rollup, or a minute ago. Its message is that end.
        NotSummarizedError = Class.new(StandardError)

        READ_FAILED = 'This section could not be read. Run the report again, or use a shorter time range.'
        NOT_READ = 'This section was not read, because %<section>s could not be read.'
        QUERIES_NOT_READ = 'The queries behind %<wait_event_types>s could not be read. Run the report again.'
        QUERIES_REMOVED = 'pg_ash removed the raw samples of the busiest minutes before the queries behind ' \
          '%<wait_event_types>s could be read.'
        QUERY_TEXT_FAILED = 'Query text could not be read for %<section>s, so queries in it can be without text. ' \
          'Run the report again.'
        SAMPLING_OFF = 'Sampling is turned off, so no new activity is recorded.'
        OWN_SESSIONS_ONLY = 'Only sessions of the GitLab database user are sampled, because it lacks the ' \
          'privileges of pg_read_all_stats.'
        NO_QUERY_TEXT = 'Query text is not available, because pg_stat_statements is not installed.'
        NOT_INSTALLED = 'pg_ash is not installed.'
        NOT_SUPPORTED = 'pg_ash %<installed>s is installed, but this version of GitLab reads pg_ash %<supported>s.'

        LEGEND = {
          about: 'Active session history of the main PostgreSQL database of a GitLab instance. pg_ash samples ' \
            'the active sessions every sample_interval, and this report summarizes the samples of one time ' \
            'range.',
          load: 'Load is in average active sessions: the average number of sessions that were running or ' \
            'waiting at the same time. An average of 1 means one session ran or waited for the whole period, ' \
            'or two sessions for half of it.',
          values: 'avg_aas is the average over the whole period that the section covers, including minutes ' \
            'without samples. peak_aas is the highest value in it and p99_aas the 99th percentile. ' \
            'total_avg_aas is the sum of avg_aas over the wait event types. peak_aas and p99_aas are null ' \
            'when pg_ash read a source coarser than a minute.',
          shares: 'pct is a share in percent. In wait_event_types and top_queries it is the share of all load ' \
            'in the covered period. In busiest_period it is the share of the load of that wait event type in ' \
            'those minutes. The lists are limited as limits says, so shares that add up to less than 100 ' \
            'can mean that load is in rows that are not listed. Each share is rounded to two decimals.',
          wait_event_types: 'PostgreSQL wait event types, and two labels of pg_ash. CPU* counts sessions that ' \
            'were active without a wait event: they were running on the CPU, or in a part of PostgreSQL that ' \
            'does not report wait events. Client counts sessions that PostgreSQL reported as waiting for the ' \
            'application, which includes sessions that were idle in a transaction. IdleTx counts only the ' \
            'sessions that PostgreSQL reported as idle in a transaction without a wait event. Timeout is ' \
            'a wait for a timer to end, such as pg_sleep, and not a statement timeout.',
          window: 'requested is the time range asked for, or null for the last hour. read is the range ' \
            'pg_ash was asked for: whole minutes, at least 61 minutes, ending no later than the newest minute ' \
            'summary. ' \
            'covered is the period that pg_ash read and source the table it read. Minutes in it can be ' \
            'without samples. In every range, from is included and to is not.',
          queries: 'query_id is null for load that pg_ash could not attribute to a query, such as queries ' \
            'that wait for a table lock. In top_queries that row also holds the load of queries that were ' \
            'not among the top queries of a minute, because minute summaries keep only those. query_text ' \
            'comes from pg_stat_statements with values replaced by placeholders and comments removed. It is ' \
            'null when the extension has no text for the query, when the statement type is not shown, or ' \
            'when errors lists query_text.',
          busiest_period: "The #{BUSIEST_PERIOD_MINUTES} consecutive minutes with the most load in the " \
            'requested time range, and the queries behind the wait event types with the most load in those ' \
            'minutes. Its values cover those minutes only. These queries come from raw samples, so ' \
            'queries_available is false when pg_ash no longer has them. They can include queries that ' \
            'top_queries does not list, because minute summaries keep only the top queries of each minute. ' \
            'busiest_period is null when the requested time range has no load or is shorter than ' \
            "#{BUSIEST_PERIOD_MINUTES} minutes, when pg_ash read hourly summaries, or when errors lists it.",
          timeline: 'One row for each bucket that has samples. buckets is the number of buckets in the time ' \
            'range and buckets_with_samples the number of rows. A bucket that is not listed counts as no ' \
            'load. bucket_seconds is the width of a bucket: 60, or 3600 when pg_ash read hourly summaries, ' \
            'or null with a single bucket. In a row, the first value is the start of the bucket in UTC, ' \
            'total is the sum of the wait event types, and the other values are avg_aas for each wait event ' \
            'type, or null when pg_ash returned no value for it.',
          data_quality: 'What limits the data when the report is created, which can differ from the time ' \
            'range. pg_ash_status holds values as the gitlab:db:pg_ash:status Rake task prints them: ' \
            'counters as strings, times in the PostgreSQL format and sample_interval as an ISO 8601 duration. ' \
            'The counters are totals, except consecutive_rotate_failures, the number of rotations in a row ' \
            'that failed. None of them is a count for the time range. all_sessions_sampled is false when the ' \
            'GitLab database user lacks the privileges of pg_read_all_stats, so only its own sessions are ' \
            'sampled. query_text_available is false when pg_stat_statements is not installed.',
          limits: 'The most rows that a list has. busiest_period_wait_event_types is the most wait event ' \
            'types that busiest_period has queries for. query_text_included is false when the report was ' \
            'created without query text.',
          read_duration_s: 'The seconds each section took to read from the database. errors names sections ' \
            'the same way. overview is the read of wait_event_types and top_queries. In errors, query_text ' \
            'means that a read of query text failed, and queries in the section it names can be without text. ' \
            'busiest_period_queries means that busiest_period holds only the wait event types read before a ' \
            'read failed.',
          caveats: 'A minute without samples counts as no load, so no load does not prove that the database ' \
            'was idle. Load is not latency: it says how many sessions were active, not how long a query took. ' \
            'A session that waits for a lock is not necessarily the session that holds it. The report has no ' \
            'number of CPU cores, so it cannot say whether the CPU was saturated. query_text is the text that ' \
            'pg_stat_statements has when the report is created. Only the main database on the primary is ' \
            'covered. Load on read replicas is not included.'
        }.freeze

        # @param from [String, nil] ISO 8601 start with a time zone; nil with to for the last hour
        # @param to [String, nil] ISO 8601 end with a time zone
        # @param with_query_text [Boolean] false leaves query text out
        # @param connection [ActiveRecord::ConnectionAdapters::AbstractAdapter]
        # @param now [Time]
        def initialize(
          from: nil, to: nil, with_query_text: true, connection: ApplicationRecord.connection, now: Time.current)
          @from = from
          @to = to
          @with_query_text = with_query_text
          @connection = connection
          @now = now
          @installer = Installer.new(connection)
          @errors = []
          @read_duration_s = {}
        end

        # @return [Hash] the document. Without pg_ash, or with a version that this GitLab version
        #   cannot read, it holds only what identifies the instance and a message that says why.
        # @raise [Report::InvalidWindowError] when from and to are not a valid time range
        # @raise [NotSummarizedError] when the time range starts at or after the end of what the report can read
        def build
          version = installer.installed_version
          return identification(version).merge(installed: false, message: NOT_INSTALLED) unless version

          unless version == VENDORED_VERSION
            message = format(NOT_SUPPORTED, installed: version, supported: VENDORED_VERSION)
            return identification(version).merge(installed: true, supported: false, message: message)
          end

          identification(version).merge(installed: true, supported: true, **sections)
        end

        private

        attr_reader :from, :to, :with_query_text, :connection, :now, :installer, :errors, :read_duration_s

        def identification(version)
          {
            schema_version: SCHEMA_VERSION,
            generated_at: now.utc.iso8601,
            gitlab_version: Gitlab::VERSION,
            postgresql_version: ApplicationRecord.database.version,
            pg_ash_version: version,
            supported_pg_ash_version: VENDORED_VERSION,
            database: Gitlab::Database::MAIN_DATABASE_NAME
          }
        end

        def sections
          window = read_section(:window) { window_to_read }
          data_quality = read_section(:data_quality, needs: :window) { data_quality(window) }
          overview = read_section(:overview, needs: :window) { read_overview(window) } || {}
          timeline = read_section(:timeline, needs: :overview) { timeline(window, overview[:wait_event_types]) }
          busiest_period = read_section(:busiest_period, needs: :timeline) { busiest_period(timeline) }

          # What says how far to trust the data comes before the data, and the long timeline last.
          {
            window: ({ requested: requested, read: time_range(window), covered: overview[:coverage] } if window),
            data_quality: data_quality,
            errors: errors,
            read_duration_s: read_duration_s,
            legend: LEGEND,
            limits: limits,
            total_avg_aas: overview[:wait_event_types]&.sum { |type| type[:avg_aas].to_f }&.round(2),
            wait_event_types: overview[:wait_event_types],
            top_queries: queries(overview[:top_queries]),
            busiest_period: busiest_period,
            timeline: without_empty_buckets(timeline)
          }
        end

        # @note Database errors can carry SQL and internal detail, so the document gets a generic message.
        #   A section that needs one that could not be read is listed too, so that it does not look empty.
        def read_section(name, needs: nil)
          return skip_section(name, needs) if needs && errors.any? { |error| error[:section] == needs }

          started_at = Gitlab::Metrics::System.monotonic_time
          yield
        rescue ActiveRecord::StatementInvalid => e
          Gitlab::ErrorTracking.track_exception(e, section: name)
          errors << { section: name, message: READ_FAILED }

          nil
        ensure
          read_duration_s[name] = (Gitlab::Metrics::System.monotonic_time - started_at).round(3) if started_at
        end

        def skip_section(name, needed)
          errors << { section: name, message: format(NOT_READ, section: needed) }

          nil
        end

        def read_overview(window)
          reader = report(window)
          overview = reader.overview
          query_text_not_read(:top_queries) if reader.query_text_failed?

          overview
        end

        # @note Report drops the text when it cannot be read. The load is still worth having,
        #   so the document keeps the section and lists the text as an error.
        def query_text_not_read(section)
          errors << { section: :query_text, message: format(QUERY_TEXT_FAILED, section: section) }
        end

        # @note The overview ends at the newest minute rollup, as on the Database diagnostics tab.
        #   A time without a zone would be read in the time zone of the server.
        def window_to_read
          raise Report::InvalidWindowError unless [from, to].compact.all? { |time| time.match?(TIME_ZONE) }

          newest_rollup = report(nil).rollup_watermark
          window = Report.window(Report::OVERVIEW, from: from, to: to, latest_end: newest_rollup, now: now)
          return window unless requested_start && requested_start >= window.end

          # pg_ash would move the time range back to that end, and report other minutes than asked for.
          raise NotSummarizedError, window.end.utc.iso8601
        end

        def requested_start
          Time.iso8601(from).utc.beginning_of_minute if from
        end

        def requested
          { from: Time.iso8601(from).utc.iso8601, to: Time.iso8601(to).utc.iso8601 } if from
        end

        def limits
          {
            wait_event_types: Report::WAIT_EVENT_TYPE_LIMIT,
            queries: Report::QUERY_LIMIT,
            busiest_period_wait_event_types: BUSIEST_PERIOD_WAIT_EVENT_TYPES,
            query_text_characters: Report::QUERY_TEXT_LIMIT,
            query_text_included: with_query_text
          }
        end

        def data_quality(window)
          facts = {
            sampling_enabled: Gitlab::CurrentSettings.pg_ash_sampling_enabled,
            all_sessions_sampled: installer.sampling_warning.nil?
          }
          reader = report(nil)
          facts[:query_text_available] = reader.query_text_available?
          facts[:pg_ash_status] = reader.status.slice(*STATUS_METRICS)

          facts.merge(warnings: warnings(facts, window))
        end

        def warnings(facts, window)
          [
            (SAMPLING_OFF unless facts[:sampling_enabled]),
            stale_end_warning(window),
            last_sample_warning(facts.dig(:pg_ash_status, 'last_sample_ts'), window),
            (OWN_SESSIONS_ONLY unless facts[:all_sessions_sampled]),
            (NO_QUERY_TEXT unless facts[:query_text_available])
          ].compact
        end

        # @note pg_ash moves a time range that ends after its newest minute summary back to it.
        def stale_end_warning(window)
          requested_end = [to ? Time.iso8601(to) : now, now].min
          return unless requested_end - window.end > STALE_AFTER

          "The newest minute summary of pg_ash is from #{window.end.utc.iso8601}, so the report ends there " \
            'and not at the requested end.'
        end

        def last_sample_warning(last_sample_ts, window)
          last_sample_at = Time.zone.parse(last_sample_ts.to_s)
          return 'pg_ash has no samples.' unless last_sample_at
          return unless last_sample_at < window.end

          "The last sample is from #{last_sample_at.utc.iso8601}, before the end of the time range. " \
            'The minutes after it have no samples.'
        end

        # @return [Hash, nil] one row for each bucket, with the load of every wait event type next to each other
        def timeline(window, wait_event_types)
          types = Array(wait_event_types).pluck(:wait_event_type)
          return if types.empty?

          series = report(window).timelines(wait_event_types: types)
          loads = series.transform_values { |rows| rows.to_h { |row| row.values_at(:bucket_start, :avg_aas) } }
          bucket_starts = series.values.flatten.pluck(:bucket_start).uniq.sort

          {
            source: series.values.flatten.first&.fetch(:source),
            bucket_seconds: bucket_seconds(bucket_starts),
            columns: ['bucket_start', 'total', *types],
            rows: bucket_starts.map { |bucket_start| timeline_row(bucket_start, types, loads) }
          }
        end

        def bucket_seconds(bucket_starts)
          return if bucket_starts.size < 2

          (Time.iso8601(bucket_starts.second) - Time.iso8601(bucket_starts.first)).to_i
        end

        def timeline_row(bucket_start, types, loads)
          values = types.map { |type| loads[type][bucket_start] }

          [bucket_start, (values.compact.sum.round(2) if values.any?), *values]
        end

        # @note A day has 1,440 minutes, and most of them can be without samples.
        def without_empty_buckets(timeline)
          return unless timeline

          rows = timeline[:rows].select { |_bucket_start, total| total }

          {
            **timeline.except(:rows, :columns),
            buckets: timeline[:rows].size,
            buckets_with_samples: rows.size,
            columns: timeline[:columns],
            rows: rows
          }
        end

        def busiest_period(timeline)
          minutes = busiest_minutes(timeline)
          return unless minutes

          period = Time.iso8601(minutes.first.first)..(Time.iso8601(minutes.last.first) + 1.minute)
          drill_down = report(period)
          types = wait_event_type_queries(drill_down, busiest_wait_event_types(timeline, minutes))
          query_text_not_read(:busiest_period) if drill_down.query_text_failed?

          { **busiest_load(period, minutes), queries_available: true, wait_event_types: types }
        rescue Report::QueryDetailsUnavailableError
          { **busiest_load(period, minutes), queries_available: false, wait_event_types: [] }
        end

        # @note Once a read times out or pg_ash has removed the raw samples, the rest would fail too, because the
        #   reads share one budget and one period. The wait event types read before it are kept, and the rest are
        #   listed under their own error key, so that an error with the key busiest_period still means no section.
        def wait_event_type_queries(drill_down, types)
          types.each_with_object([]) do |type, read|
            read << { wait_event_type: type, queries: queries(drill_down.queries(wait_event_type: type)) }
          rescue ActiveRecord::StatementInvalid, Report::QueryDetailsUnavailableError => e
            raise if read.empty?

            queries_not_read(e, types.drop(read.size))
            break read
          end
        end

        def queries_not_read(error, types)
          message = if error.is_a?(Report::QueryDetailsUnavailableError)
                      QUERIES_REMOVED
                    else
                      Gitlab::ErrorTracking.track_exception(error, section: :busiest_period)
                      QUERIES_NOT_READ
                    end

          errors << { section: :busiest_period_queries, message: format(message, wait_event_types: types.join(', ')) }
        end

        def busiest_load(period, minutes)
          { **time_range(period), total_avg_aas: (load_of(minutes) / minutes.size).round(2) }
        end

        # @note A time range shorter than pg_ash reads starts earlier, and those minutes were not asked for.
        # @return [Array<Array>, nil] the consecutive timeline rows of the requested time range with the
        #   most load, or nil without load or when the buckets are not minutes
        def busiest_minutes(timeline)
          return unless timeline && timeline[:bucket_seconds] == 60

          first = requested_start&.iso8601
          rows = timeline[:rows].drop_while { |bucket_start, _total| first && bucket_start < first }
          return if rows.size < BUSIEST_PERIOD_MINUTES

          minutes = rows.each_cons(BUSIEST_PERIOD_MINUTES).max_by { |candidate| load_of(candidate) }
          minutes if load_of(minutes) > 0
        end

        def load_of(rows)
          rows.sum { |_bucket_start, total| total.to_f }
        end

        def busiest_wait_event_types(timeline, minutes)
          types = timeline[:columns].drop(2)
          loads = types.each_with_index.to_h { |type, index| [type, minutes.sum { |row| row[index + 2].to_f }] }

          loads.select { |_type, load| load > 0 }
            .max_by(BUSIEST_PERIOD_WAIT_EVENT_TYPES) { |_type, load| load }
            .map(&:first)
        end

        def queries(rows)
          return rows if with_query_text || rows.nil?

          rows.map { |row| row.except(:query_text) }
        end

        def time_range(range)
          { from: range.begin.utc.iso8601, to: range.end.utc.iso8601 }
        end

        # @note Each section gets a report of its own, and with it the read budget that a request of the tab has.
        def report(window)
          Report.new(window, connection, with_query_text: with_query_text)
        end
      end
    end
  end
end
