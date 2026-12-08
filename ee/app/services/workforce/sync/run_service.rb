# frozen_string_literal: true

module Workforce
  module Sync
    # One sync run of a tenant's people and workforce units: fetch, normalize, match, write, then record the
    # outcome. Nothing is written before both reports are fetched and checked, so a rejected report changes
    # nothing. Logs carry identifiers and counts only, never personal data.
    class RunService
      include Gitlab::Loggable

      # Phase 1 syncs Workday supervisory organizations only.
      UNIT_TYPE = 'supervisory'

      # Any other error of the HR source records source_failed. An error that isn't one of the source's is a bug and
      # is raised.
      SOURCE_FAILURE_REASONS = {
        Workforce::Sources::Base::EmptyReportError => :report_empty,
        Workforce::Sources::Base::MissingColumnsError => :report_invalid
      }.freeze

      # @param hierarchy [Workforce::Hierarchy]
      # @param source [Workforce::Sources::Base] the tenant's HR source
      def initialize(hierarchy, source:)
        @hierarchy = hierarchy
        @source = source
        @run_id = SecureRandom.uuid
      end

      # @return [ServiceResponse]
      # @raise [ActiveRecord::ActiveRecordError] when a database statement fails, possibly after some rows are
      #   written; the next run converges
      def execute
        started_at
        # Checked before the source is called, so an unsupported tenant never reaches the HR source.
        group = tenant_group

        rows = source.people.to_a
        unit_rows = source.workforce_units.to_a
        people, defects = Normalizer.call(rows)
        units, unit_defects = UnitNormalizer.call(unit_rows, person_xids: people.to_set(&:external_xid))
        empty_report = empty_report(people, units)
        return failure(:report_empty, failed_report: empty_report) if empty_report

        memberships, membership_defects = MembershipResolver.call(people, unit_xids: units.to_set(&:external_xid))
        matches, match_defects = IdentityMatching::Matcher.new(group).call(people)
        Workforce::SyncDefect.delete_for_hierarchy(hierarchy)
        counts = write(people, matches, units, memberships)
        defects += unit_defects + membership_defects + match_defects

        Workforce::SyncDefect.insert_for_hierarchy(hierarchy, defects)
        hierarchy.update!(last_sync_status: :success, last_sync_failure_reason: nil,
          last_successful_sync_at: Time.current)
        # Like people_count, units_count is the report's rows. Memberships have no report of their own.
        success(rows, people, matches, defects,
          counts.merge(units_count: unit_rows.size, memberships_count: memberships.size))
      rescue Workforce::Sources::Base::Error => e
        failure(SOURCE_FAILURE_REASONS.fetch(e.class, :source_failed), failed_report: e.try(:report),
          error_class: e.class.name)
      rescue ReportInvalid => e
        failure(:report_invalid, failed_report: e.report, error_class: e.class.name)
      rescue ActiveRecord::ActiveRecordError => e
        failure(:apply_failed, error_class: e.class.name)

        raise
      end

      private

      attr_reader :hierarchy, :source, :run_id

      def started_at
        @started_at ||= Time.current
      end

      # @note A report with no valid rows, such as an empty report or one whose ID column was renamed, would delete
      #   every stored person or unit. It is rejected so the stored hierarchy stays until the source is fixed.
      def empty_report(people, units)
        return :people if people.empty?

        :workforce_units if units.empty?
      end

      # @note Only group tenants match users until https://gitlab.com/gitlab-org/gitlab/-/work_items/638894.
      def tenant_group
        hierarchy.group || raise(ArgumentError, 'The workforce hierarchy sync supports group tenants only')
      end

      # @note The write order of the epic: every upsert root to leaf, then every remove in reverse, so each
      #   statement sees the rows it points to and no delete cascades.
      def write(people, matches, units, memberships)
        unit_writer = UnitWriter.new(hierarchy, UNIT_TYPE, units)
        people_writer = PeopleWriter.new(hierarchy, people, matches)
        # The id maps gain the new units and people as their upserts run, before the membership upsert reads them.
        membership_writer = MembershipWriter.new(hierarchy, UNIT_TYPE, memberships,
          person_ids: people_writer.person_ids, unit_ids: unit_writer.unit_ids)

        {}.merge(
          unit_writer.upsert, people_writer.upsert, membership_writer.upsert,
          membership_writer.remove, people_writer.remove, unit_writer.remove
        )
      end

      def success(rows, people, matches, defects, counts)
        payload = {
          people_count: rows.size,
          invalid: rows.size - people.size,
          matched: matches.size,
          unmatched: people.size - matches.size,
          defects: defects.size,
          **counts
        }
        log(outcome: 'success', **payload)

        ServiceResponse.success(payload: payload)
      end

      # @note The last successful sync time is kept, so the integration page still shows when data last landed.
      def failure(reason, failed_report: nil, error_class: nil)
        hierarchy.update!(last_sync_status: :failed, last_sync_failure_reason: reason)
        log(outcome: 'failed', failure_reason: reason.to_s,
          **{ failed_report: failed_report&.to_s, Labkit::Fields::ERROR_TYPE => error_class }.compact)

        ServiceResponse.error(message: 'The workforce hierarchy sync failed', reason: reason)
      end

      def log(**fields)
        finished_at = Time.current

        Gitlab::AppJsonLogger.info(build_structured_payload_labkit(
          Labkit::Fields::LOG_MESSAGE => 'Workforce hierarchy sync finished',
          hierarchy_id: hierarchy.id,
          run_id: run_id,
          started_at: started_at.utc.iso8601(3),
          finished_at: finished_at.utc.iso8601(3),
          Labkit::Fields::DURATION_S => (finished_at - started_at).round(6),
          **fields
        ))

        nil
      end
    end
  end
end
