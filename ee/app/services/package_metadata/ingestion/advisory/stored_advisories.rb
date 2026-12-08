# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- follows existing package_metadata services pattern
  module Ingestion
    module Advisory
      # Reads the stored advisories of a slice before the upsert overwrites them.
      class StoredAdvisories
        FIELDS = %i[id advisory_xid source_xid scan_queued_at cvss_v2 cvss_v3 cvss_v4 published_date identifiers].freeze

        # @param data_object [PackageMetadata::AdvisoryDataObject, PackageMetadata::Advisory]
        # @return [Array(String, String)] advisory_xid and source_xid
        def self.key(data_object)
          [data_object.advisory_xid, data_object.source_xid]
        end

        def initialize(import_data)
          @advisories = load_advisories(import_data)
        end

        # @param key [Array(String, String)] see .key
        # @return [PackageMetadata::Advisory, nil] nil when the advisory is new
        def [](key)
          advisories[key]
        end

        private

        attr_reader :advisories

        def load_advisories(import_data)
          return {} if import_data.empty?

          PackageMetadata::Advisory
            .select(*FIELDS)
            .by_advisory_and_source_xids(import_data.map(&:advisory_xid).uniq, import_data.map(&:source_xid).uniq)
            .index_by { |advisory| self.class.key(advisory) }
        end
      end
    end
  end
end
