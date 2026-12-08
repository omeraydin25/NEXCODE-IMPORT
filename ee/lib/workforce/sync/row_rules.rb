# frozen_string_literal: true

module Workforce
  module Sync
    # The identifier rules every report's normalizer applies, and how it records a defect. An includer
    # defines #defects, and the constants REPORT (:people or :workforce_units) and SUBJECT_KIND.
    module RowRules
      MAX_LENGTH = 255

      # @param xid [String]
      # @return [String, nil] the identifier, when it fits the defect's related_xid column
      def self.related_xid(xid)
        xid if xid.length <= MAX_LENGTH
      end

      private

      # @param rows [Array<#external_id>]
      # @return [Set<String>] the identifiers that appear more than once
      def duplicate_xids(rows)
        rows.filter_map(&:external_id).tally.select { |_, count| count > 1 }.keys.to_set
      end

      # @note Every copy of a duplicated identifier is left out: no copy can be trusted over the others.
      # @param row [#row_number, #external_id]
      # @param duplicates [Set<String>]
      # @return [Hash, nil] the row's row_number and external_xid, or nil when the row is left out
      # @raise [ReportInvalid]
      def locate(row, duplicates)
        external_xid = row.external_id
        return defect(:missing_identifier, row_number: row.row_number) if external_xid.nil?

        validate_length!(external_xid)
        locator = { row_number: row.row_number, external_xid: external_xid }
        return defect(:duplicate_identifier, **locator) if duplicates.include?(external_xid)

        locator
      end

      # @note An identifier this long breaks the report contract, so the run fails for someone to
      #   investigate instead of silently dropping rows.
      # @param external_xid [String]
      # @return [void]
      # @raise [ReportInvalid]
      def validate_length!(external_xid)
        return if external_xid.length <= MAX_LENGTH

        report = self.class::REPORT
        raise ReportInvalid.new(
          "The #{report.to_s.tr('_', ' ')} report has an identifier longer than #{MAX_LENGTH} characters",
          report: report
        )
      end

      # @param reason [Symbol]
      # @param locator [Hash] row_number and, when known, external_xid and related_xid
      # @return [nil]
      def defect(reason, **locator)
        defects << { subject_kind: self.class::SUBJECT_KIND, reason: reason, **locator }

        nil
      end
    end
  end
end
