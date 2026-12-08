# frozen_string_literal: true

module Workforce
  module Sources
    # Contract between the workforce hierarchy sync and an HR source. The sync and the
    # connection test depend only on this class, so another source can be added behind it.
    class Base
      Error = Class.new(StandardError)
      AuthenticationError = Class.new(Error)
      UnreachableError = Class.new(Error)
      InvalidResponseError = Class.new(Error)
      ResponseTooLargeError = Class.new(Error)

      # Raised instead of returning rows, so the sync never reads a report whose column was renamed.
      class MissingColumnsError < Error
        attr_reader :report, :columns

        # @param report [Symbol] `:people` or `:workforce_units`
        # @param columns [Array<String>]
        def initialize(report, columns)
          @report = report
          @columns = columns

          super("The #{report} report is missing these columns: #{columns.join(', ')}")
        end
      end

      # Raised instead of returning no rows, so the sync never replaces a workforce with an empty report.
      class EmptyReportError < Error
        attr_reader :report

        # @param report [Symbol] `:people` or `:workforce_units`
        def initialize(report)
          @report = report

          super("The #{report} report returned no rows")
        end
      end

      # @return [Array<Workforce::Sources::ReportProbe>] one entry per report, saying whether it
      #   can be fetched and has the required columns, or one entry for the token when it cannot be obtained
      def probe
        raise Gitlab::AbstractMethodError
      end

      # @return [Enumerator::Lazy<Workforce::Sources::PersonRow>]
      # @raise [Workforce::Sources::Base::Error]
      def people
        raise Gitlab::AbstractMethodError
      end

      # @return [Enumerator::Lazy<Workforce::Sources::UnitRow>]
      # @raise [Workforce::Sources::Base::Error]
      def workforce_units
        raise Gitlab::AbstractMethodError
      end
    end
  end
end
