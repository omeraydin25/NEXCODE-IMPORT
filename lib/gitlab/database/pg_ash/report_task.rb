# frozen_string_literal: true

module Gitlab
  module Database
    module PgAsh
      # Body of the gitlab:db:pg_ash:report Rake task.
      class ReportTask
        InvalidParameterError = Class.new(StandardError)

        FORMATS = %w[text json].freeze
        TIMELINE_PLACEHOLDER = 'timeline rows'
        TIME_FORMAT = 'an ISO 8601 time with a time zone, such as 2026-01-31T14:00:00Z'

        # @param env [Hash] the optional FORMAT, FROM, TO and QUERY_TEXT
        # @param io [IO] where the report goes, and nothing else
        def initialize(env, io)
          @env = env
          @io = io
        end

        # @return [Boolean] false when the report has sections that could not be read
        # @raise [InvalidParameterError]
        def run
          json = output_format == 'json'
          validate_time_range
          document = ReportDocument.new(from: from, to: to, with_query_text: with_query_text).build

          if json
            io.puts(render_json(document))
          else
            ReportPrinter.new(document, io).print
          end

          document[:errors].blank?
        rescue Report::InvalidWindowError
          invalid_time_range('The time range must start at most 30 days before the newest minute summary of pg_ash')
        rescue ReportDocument::NotSummarizedError => e
          invalid_time_range("FROM must be before #{e.message}, where the data that the report can read ends")
        end

        private

        attr_reader :env, :io

        # @note One line for each row of the timeline keeps a day of minutes readable, and half the size.
        #   The timeline is the last key, so the last placeholder in the output is the one to replace.
        def render_json(document)
          rows = document.dig(:timeline, :rows)
          return Gitlab::Json.pretty_generate(document) if rows.blank?

          lines = rows.map { |row| "      #{Gitlab::Json.generate(row)}" }.join(",\n")
          placeholder = Gitlab::Json.generate(TIMELINE_PLACEHOLDER)
          before, _, after = Gitlab::Json
            .pretty_generate(document.merge(timeline: document[:timeline].merge(rows: TIMELINE_PLACEHOLDER)))
            .rpartition(placeholder)

          "#{before}[\n#{lines}\n    ]#{after}"
        end

        def output_format
          value = parameter('FORMAT')&.downcase || 'text'
          return value if FORMATS.include?(value)

          raise InvalidParameterError, "FORMAT must be one of #{FORMATS.join(', ')}, got: #{value.inspect}"
        end

        def with_query_text
          value = parameter('QUERY_TEXT')
          return true unless value

          boolean = Gitlab::Utils.to_boolean(value)
          return boolean unless boolean.nil?

          raise InvalidParameterError, "QUERY_TEXT must be true or false, got: #{value.inspect}"
        end

        # @note The mistakes an administrator is likely to make get a message of their own.
        def validate_time_range
          return unless from || to

          invalid_time_range('FROM and TO must both be set') unless from && to

          range = time('FROM', from).beginning_of_minute..time('TO', to).beginning_of_minute
          invalid_time_range('TO must be at least a minute after FROM') unless range.begin < range.end
          invalid_time_range('FROM must be in the past') unless range.begin.past?
          return unless range.end - range.begin > Report::OVERVIEW[:allowed].end

          invalid_time_range('FROM and TO must be at most 24 hours apart')
        end

        def time(name, value)
          raise ArgumentError unless value.match?(ReportDocument::TIME_ZONE)

          Time.iso8601(value)
        rescue ArgumentError
          raise InvalidParameterError, "#{name} must be #{TIME_FORMAT}, got: #{value.inspect}"
        end

        def invalid_time_range(message)
          raise InvalidParameterError, "#{message}, got: FROM=#{from.inspect} TO=#{to.inspect}"
        end

        def from
          parameter('FROM')
        end

        def to
          parameter('TO')
        end

        def parameter(name)
          env[name].presence&.strip
        end
      end
    end
  end
end
