# frozen_string_literal: true

module Workforce
  module Sync
    # Raised when a report breaks its contract, so the run is rejected before anything is written.
    class ReportInvalid < StandardError
      attr_reader :report

      # @param message [String] with no value from the report
      # @param report [Symbol] :people or :workforce_units
      def initialize(message, report:)
        super(message)
        @report = report
      end
    end
  end
end
