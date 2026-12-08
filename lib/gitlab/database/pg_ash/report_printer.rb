# frozen_string_literal: true

module Gitlab
  module Database
    module PgAsh
      # Prints a {ReportDocument} as text for a terminal.
      class ReportPrinter
        QUERY_TEXT_WIDTH = 80
        # A terminal cannot show a day of minutes, so longer time ranges have several minutes in a row.
        TIMELINE_ROWS = 61
        NOT_AVAILABLE = 'Not available.'
        NO_BUSIEST_MINUTES = 'The requested time range has no load, or is shorter than ' \
          "#{ReportDocument::BUSIEST_PERIOD_MINUTES} minutes.".freeze
        HOURLY_SUMMARIES = 'pg_ash read hourly summaries for the time range, which have no minutes.'
        QUERY_TEXT_LEFT_OUT = 'Query text was left out of this report.'
        NOTE_WIDTH = 100
        NOTES = [
          'Load is in average active sessions: the average number of sessions that were running or waiting ' \
            'at the same time.',
          'Share is the share of the load in the covered period. In Queries in the busiest minutes, it is ' \
            'the share of the load of that wait event type in those minutes.',
          '"not attributed" is load that pg_ash could not attribute to a query, such as queries that wait ' \
            'for a table lock. In Top queries, it is also the load of queries that were not among the top ' \
            'queries of a minute.',
          'A query is "not available" when pg_stat_statements has no text for it, when its statement type ' \
            'is not shown, or when Errors lists query_text.',
          'A minute without samples counts as no load, so no load does not prove that the database was idle.',
          'Only the main database on the primary is covered. Load on read replicas is not included.'
        ].freeze

        # @param document [Hash] from {ReportDocument#build}
        # @param io [IO]
        def initialize(document, io)
          @document = document
          @io = io
        end

        # @return [void]
        def print
          return io.puts(document[:message]) unless document[:supported]

          print_identification
          print_window
          print_data_quality
          print_wait_event_types
          print_queries('Top queries', document[:top_queries])
          print_timeline
          print_busiest_period
          print_errors
          print_notes
          print_read_duration

          nil
        end

        private

        attr_reader :document, :io

        def print_identification
          io.puts('Active session history report')
          io.puts("Generated at #{document[:generated_at]}")
          io.puts("GitLab #{document[:gitlab_version]}, PostgreSQL #{document[:postgresql_version]}, " \
            "pg_ash #{document[:pg_ash_version]}, #{document[:database]} database")
        end

        def print_window
          window = document[:window]

          heading('Time range (UTC)')
          return line(NOT_AVAILABLE) unless window

          covered = window[:covered]
          table([
            ['Requested', window[:requested] ? range(window[:requested]) : 'last hour'],
            ['Read', range(window[:read])],
            ['Covered', covered ? "#{range(covered)} from #{covered[:source]}" : no_coverage]
          ])
        end

        def print_data_quality
          quality = document[:data_quality]

          heading('Data quality (when the report was created)')
          return line(NOT_AVAILABLE) unless quality

          table([
            ['Sampling turned on', yes_no(quality[:sampling_enabled])],
            ['All sessions sampled', yes_no(quality[:all_sessions_sampled])],
            ['Query text available', yes_no(quality[:query_text_available])],
            *quality[:pg_ash_status].to_a
          ])
          quality[:warnings].each { |warning| line("Warning: #{warning}") }
        end

        def print_wait_event_types
          types = document[:wait_event_types]

          heading('Load by wait event type (average active sessions)')
          return line(NOT_AVAILABLE) unless types
          return line('No load.') if types.empty?

          table(
            types.map { |type| [type[:wait_event_type], *loads(type)] },
            headers: ['Wait event type', 'Average', 'Peak', 'p99', 'Share']
          )
        end

        def print_queries(title, queries, indent: 1)
          heading(title) if title
          return line(NOT_AVAILABLE, indent) unless queries
          return line('No load.', indent) if queries.empty?

          with_text = queries.first.key?(:query_text)
          # The load without a query comes last, as on the Database diagnostics tab.
          rows = queries.partition { |query| query[:query_id] }.flatten.map do |query|
            [query[:query_id] || 'not attributed', *loads(query), *(query_text(query) if with_text)]
          end

          table(rows, indent, headers: ['Query ID', 'Average', 'Peak', 'p99', 'Share', *('Query' if with_text)])
          line(QUERY_TEXT_LEFT_OUT) if title && !with_text
        end

        def print_timeline
          timeline = document[:timeline]

          heading('Timeline (average active sessions)')
          return line(failed?(:timeline) ? NOT_AVAILABLE : 'No load.') unless timeline
          return line('No load.') if timeline[:rows].empty?

          minutes = minutes_in_a_row(timeline)
          types = timeline[:columns].drop(2)

          if minutes > 1
            line("Each row is the average of up to #{minutes} minutes, and Peak is its busiest minute. " \
              'To get every minute that has samples, use FORMAT=json.')
            table(grouped_rows(timeline[:rows], minutes), headers: ['Start (UTC)', 'Average', 'Peak', *types])
          else
            table(
              timeline[:rows].map { |start, *loads| [start, *loads.map { |load| number(load) }] },
              headers: ['Start (UTC)', 'Total', *types]
            )
          end

          print_buckets_without_samples(timeline)
        end

        def minutes_in_a_row(timeline)
          return 1 unless timeline[:bucket_seconds] == 60

          read = document.dig(:window, :read)

          ((Time.iso8601(read[:to]) - Time.iso8601(read[:from])) / 60 / TIMELINE_ROWS).ceil
        end

        # @note A minute without samples counts as no load, so the average divides by every minute of the row.
        #   The last row has fewer minutes when the time range does not divide evenly.
        def grouped_rows(rows, minutes)
          first, last = document.dig(:window, :read).values_at(:from, :to).map { |time| Time.iso8601(time) }
          groups = rows.group_by { |start, _total| ((Time.iso8601(start) - first) / 60 / minutes).floor }

          groups.map do |index, group|
            start = first + (index * minutes).minutes
            divisor = [minutes, (last - start) / 60].min
            averages = group.map { |_start, *loads| loads }.transpose.map { |loads| loads.sum(&:to_f) / divisor }

            [start.utc.iso8601, number(averages.first),
              number(group.map(&:second).max), *averages.drop(1).map { |load| number(load) }]
          end
        end

        def print_buckets_without_samples(timeline)
          return unless timeline[:buckets_with_samples] < timeline[:buckets]

          unit = timeline[:bucket_seconds] == 60 ? 'minutes' : 'hours'
          line("#{timeline[:buckets_with_samples]} of #{timeline[:buckets]} #{unit} have samples. " \
            'The others are not listed.')
        end

        def print_busiest_period
          period = document[:busiest_period]

          heading('Queries in the busiest minutes')
          return line(no_busiest_period) unless period

          line("#{range(period)} (UTC), #{number(period[:total_avg_aas])} average active sessions")
          return line('pg_ash no longer has the raw samples of these minutes.') unless period[:queries_available]

          period[:wait_event_types].each do |type|
            line(type[:wait_event_type])
            print_queries(nil, type[:queries], indent: 2)
          end
        end

        def print_errors
          return if document[:errors].empty?

          heading('Errors')
          document[:errors].each { |error| line("#{error[:section]}: #{error[:message]}") }
        end

        def no_busiest_period
          return NOT_AVAILABLE if failed?(:busiest_period)
          return HOURLY_SUMMARIES if document.dig(:timeline, :bucket_seconds) == 1.hour.to_i

          NO_BUSIEST_MINUTES
        end

        def no_coverage
          failed?(:overview) ? 'not available' : 'no data'
        end

        def print_notes
          heading('Notes')
          NOTES.each do |note|
            lines = note.scan(/\S.{0,#{NOTE_WIDTH - 2}}\S(?=\s|\z)|\S+/o)
            lines.each_with_index { |note_line, index| line(index == 0 ? "- #{note_line}" : "  #{note_line}") }
          end
        end

        def print_read_duration
          heading(format('Read from the database in %.2f seconds', document[:read_duration_s].values.sum))
        end

        def heading(text)
          io.puts
          io.puts(text)
        end

        def line(text, indent = 1)
          io.puts("#{'  ' * indent}#{text}")
        end

        def table(rows, indent = 1, headers: nil)
          AsciiTable.new(rows, headers: headers).lines.each { |table_line| line(table_line.rstrip, indent) }
        end

        def loads(row)
          share = row[:pct] ? "#{number(row[:pct])}%" : '-'

          [number(row[:avg_aas]), number(row[:peak_aas]), number(row[:p99_aas]), share]
        end

        def number(value)
          value ? format('%.2f', value) : '-'
        end

        # @note Query text keeps its line breaks, and a quoted name can hold any character, so what would
        #   break the table, or reach the terminal as a control or Unicode format character, becomes a space.
        def query_text(query)
          return '' unless query[:query_id]

          query[:query_text]&.gsub(/[[:cntrl:]\p{Cf}]/, ' ')&.squish&.truncate(QUERY_TEXT_WIDTH) || 'not available'
        end

        def failed?(section)
          document[:errors].any? { |error| error[:section] == section }
        end

        def range(times)
          "#{times[:from]} to #{times[:to]}"
        end

        def yes_no(value)
          value ? 'yes' : 'no'
        end
      end
    end
  end
end
