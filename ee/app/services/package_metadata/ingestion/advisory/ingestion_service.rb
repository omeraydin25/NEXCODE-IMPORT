# frozen_string_literal: true

module PackageMetadata
  module Ingestion
    module Advisory
      class IngestionService
        PUBLISHED_ADVISORY_INTERVAL = 14.days

        def self.execute(import_data, sync_mode: nil)
          new(import_data, sync_mode: sync_mode).execute
        end

        def initialize(import_data, sync_mode: nil)
          @sync_mode = sync_mode
          @import_data = filter_false_positives(import_data)
          @advisory_map = {}
        end

        # V3SyncService reads this as "was the slice persisted" to decide whether to
        # advance a checkpoint, so return a Boolean rather than publish!'s value.
        def execute
          detect_changes
          ApplicationRecord.transaction do
            upsert_advisory_data
            upsert_affected_package_data
            mark_scan_queued
          end
          publish!

          true
        end

        private

        def detect_changes
          return unless Feature.enabled?(:skip_unchanged_advisory_scans, :instance)

          recent = import_data.select { |data_object| recently_published?(data_object) }
          detection = ChangeDetectionTask.new(recent, StoredAdvisories.new(recent))
          @changed_advisories = detection.execute
          @unscanned_advisories = detection.unscanned
        end

        # @note Marked in the same transaction as the upsert, so a crash or a lost job before the scan runs
        #   leaves the marker, and change detection queues the scan again on the advisory's next import.
        def mark_scan_queued
          return if changed_advisories.nil?

          ids = publishable_advisories
            .reject { |data_object| unscanned_advisories.include?(StoredAdvisories.key(data_object)) }
            .map(&:id)
          PackageMetadata::Advisory.mark_scan_queued!(ids) if ids.any?
        end

        def upsert_advisory_data
          @advisory_map = AdvisoryIngestionTask.execute(import_data)
        end

        def upsert_affected_package_data
          AffectedPackageIngestionTask.execute(import_data, advisory_map)
        end

        def publish!
          publishable_advisories.each do |data_object|
            source_xid = data_object.source_xid
            advisory_xid = data_object.advisory_xid

            log_advisory_scan('Queued scan for advisory', source_xid, advisory_xid)

            Gitlab::EventStore.publish(
              PackageMetadata::IngestedAdvisoryEvent.new(data: { advisory_id: data_object.id }))
          end
        end

        def publishable_advisories
          @publishable_advisories ||= advisory_map.values.select do |data_object|
            recently_published?(data_object) && scan_needed?(data_object)
          end
        end

        # @note Change detection calls this on import data before validation, so the date can be blank or invalid.
        def recently_published?(data_object)
          published_date = PackageMetadata::Advisory.type_for_attribute(:published_date).cast(data_object.published_date)
          return false if published_date.nil?

          now - published_date.to_time.in_time_zone(Time.zone) < PUBLISHED_ADVISORY_INTERVAL
        end

        def scan_needed?(data_object)
          return true if changed_advisories.nil?
          return true if changed_advisories.include?(StoredAdvisories.key(data_object))

          log_advisory_scan('Skipped scan for unchanged advisory', data_object.source_xid, data_object.advisory_xid)
          false
        end

        def now
          @now ||= Time.zone.now
        end

        attr_reader :import_data, :advisory_map, :sync_mode, :changed_advisories, :unscanned_advisories

        def filter_false_positives(import_data)
          import_data.reject do |data_object|
            next false unless data_object.false_positive?

            log_skipped_false_positive(data_object.source_xid, data_object.advisory_xid)
            true
          end
        end

        def log_advisory_scan(message, source_xid, advisory_xid)
          fields = { message: message, source_xid: source_xid, advisory_xid: advisory_xid }
          fields[:sync_mode] = sync_mode if sync_mode
          Gitlab::AppJsonLogger.info(**fields)
        end

        def log_skipped_false_positive(source_xid, advisory_xid)
          Gitlab::AppJsonLogger.info(message: 'Skipped false positive advisory',
            source_xid: source_xid, advisory_xid: advisory_xid)
        end
      end
    end
  end
end
