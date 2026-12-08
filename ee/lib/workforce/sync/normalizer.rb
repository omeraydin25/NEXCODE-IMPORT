# frozen_string_literal: true

module Workforce
  module Sync
    # Applies the hierarchy's rules to the people rows of a source, in memory, before anything is
    # written. The source has already checked the report's shape and cleaned each value. Rows that
    # can't be kept are left out, with a defect for each.
    class Normalizer
      include RowRules

      REPORT = :people
      SUBJECT_KIND = :person

      # Email lives only in memory and is never persisted.
      Person = Struct.new(:row_number, :external_xid, :email, :supervisory_org_xid, keyword_init: true)

      # @param rows [Array<#row_number, #external_id, #email, #unit_external_id>] the
      #   people rows of a source, such as Workforce::Sources::PersonRow
      # @return [Array(Array<Person>, Array<Hash>)] the people, and a defect for each row left out, with the
      #   attributes of Workforce::SyncDefect
      # @raise [Workforce::Sync::ReportInvalid]
      def self.call(rows)
        new(rows).call
      end

      # @param rows [Enumerable]
      def initialize(rows)
        # A source returns its rows lazily, and the rows are read twice.
        @rows = rows.to_a
        @defects = []
      end

      # @return [Array(Array<Person>, Array<Hash>)]
      # @raise [Workforce::Sync::ReportInvalid]
      def call
        duplicates = duplicate_xids(rows)
        people = rows.filter_map { |row| person(row, duplicates) }

        [people, defects]
      end

      private

      attr_reader :rows, :defects

      # @param row [#row_number, #external_id, #email, #unit_external_id]
      # @param duplicates [Set<String>]
      # @return [Person, nil]
      def person(row, duplicates)
        locator = locate(row, duplicates)
        return unless locator

        Person.new(**locator, email: row.email&.downcase, supervisory_org_xid: row.unit_external_id)
      end
    end
  end
end
