# frozen_string_literal: true

module Workforce
  module Sources
    # Outcome of probing one report of a source.
    #
    # `report` is `:people`, `:workforce_units`, or `:token` when the source could not authenticate.
    # `status` is one of `:ok`, `:authentication_failed`, `:unreachable`, `:invalid_format`,
    # `:too_large`, `:empty` or `:missing_columns`.
    class ReportProbe < Data.define(:report, :status, :missing_columns)
      # @param report [Symbol]
      # @param status [Symbol]
      # @param missing_columns [Array<String>]
      def initialize(report:, status:, missing_columns: [])
        super
      end

      # @return [Boolean]
      def ok?
        status == :ok
      end
    end
  end
end
