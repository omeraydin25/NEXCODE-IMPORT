# frozen_string_literal: true

module Workforce
  module Sources
    # Reads the people report and the workforce units report of a Workday tenant.
    # Columns that are not listed here are ignored.
    class Workday < Base
      PEOPLE_COLUMNS = {
        external_id: 'Worker_ID',
        email: 'Work_Email',
        unit_external_id: 'Supervisory_Org_ID'
      }.freeze

      UNIT_COLUMNS = {
        external_id: 'Org_ID',
        name: 'Org_Name',
        parent_external_id: 'Superior_Org_ID',
        manager_external_ids: 'Manager_ID'
      }.freeze

      PROBE_STATUSES = {
        AuthenticationError => :authentication_failed,
        UnreachableError => :unreachable,
        InvalidResponseError => :invalid_format,
        ResponseTooLargeError => :too_large
      }.freeze

      # @param integration [Integrations::Workday]
      # @param timeout [ActiveSupport::Duration, Integer] seconds allowed for each request
      # @param total_timeout [ActiveSupport::Duration, Integer, nil] seconds allowed for all requests together
      def initialize(integration, timeout: Client::DEFAULT_TIMEOUT, total_timeout: nil)
        @integration = integration
        @client = Client.new(integration, timeout: timeout, total_timeout: total_timeout)
      end

      # @return [Array<Workforce::Sources::ReportProbe>]
      def probe
        token = probe_token
        return [token] unless token.ok?

        [
          probe_report(:people, integration.people_report_url, PEOPLE_COLUMNS.values),
          probe_report(:workforce_units, integration.workforce_units_report_url, UNIT_COLUMNS.values)
        ]
      end

      # @return [Enumerator::Lazy<Workforce::Sources::PersonRow>]
      # @raise [Workforce::Sources::Base::Error]
      def people
        rows(:people, integration.people_report_url, PEOPLE_COLUMNS.values).map do |row, row_number|
          PersonRow.new(row_number: row_number, **PEOPLE_COLUMNS.transform_values { |column| text(row[column]) })
        end
      end

      # @return [Enumerator::Lazy<Workforce::Sources::UnitRow>]
      # @raise [Workforce::Sources::Base::Error]
      def workforce_units
        rows(:workforce_units, integration.workforce_units_report_url, UNIT_COLUMNS.values).map do |row, row_number|
          UnitRow.new(
            row_number: row_number,
            external_id: text(row[UNIT_COLUMNS[:external_id]]),
            name: text(row[UNIT_COLUMNS[:name]]),
            parent_external_id: text(row[UNIT_COLUMNS[:parent_external_id]]),
            manager_external_ids: Array.wrap(row[UNIT_COLUMNS[:manager_external_ids]]).filter_map { |id| text(id) }
          )
        end
      end

      private

      attr_reader :integration, :client

      # @note Both reports need the token, so a failure here is reported once and not per report.
      def probe_token
        client.authenticate

        ReportProbe.new(report: :token, status: :ok)
      rescue Error => e
        ReportProbe.new(report: :token, status: PROBE_STATUSES.fetch(e.class))
      end

      def probe_report(report, url, columns)
        entries = client.report_entries(url)
        return ReportProbe.new(report: report, status: :empty) if entries.empty?

        missing = missing_columns(entries, columns)
        status = missing.empty? ? :ok : :missing_columns

        ReportProbe.new(report: report, status: status, missing_columns: missing)
      rescue Error => e
        ReportProbe.new(report: report, status: PROBE_STATUSES.fetch(e.class))
      end

      # @note Workday leaves an empty value out of the row, so a column is missing
      #   only when no row has it.
      def missing_columns(entries, columns)
        columns.reject do |column|
          entries.any? { |entry| entry.is_a?(Hash) && entry.key?(column) }
        end
      end

      # @note Rows are numbered by their position in the report, before entries that are not rows
      #   are dropped.
      def rows(report, url, columns)
        entries = client.report_entries(url)
        raise EmptyReportError, report if entries.empty?

        missing = missing_columns(entries, columns)
        raise MissingColumnsError.new(report, missing) if missing.any?

        entries.lazy.each_with_index.filter_map { |entry, index| [entry, index + 1] if entry.is_a?(Hash) }
      end

      # @note A column built as a business object arrives as a nested structure and is not read.
      def text(value)
        return unless value.is_a?(String) || value.is_a?(Numeric)

        # PostgreSQL rejects NUL bytes in text.
        value.to_s.delete("\u0000").strip.presence
      end
    end
  end
end
