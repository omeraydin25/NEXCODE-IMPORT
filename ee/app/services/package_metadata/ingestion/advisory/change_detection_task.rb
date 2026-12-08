# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- follows existing package_metadata services pattern
  module Ingestion
    module Advisory
      # Finds the advisories in a slice that need a scan: new ones and ones whose CVSS vectors,
      # identifiers, published date or affected packages changed. Runs before the upsert overwrites them.
      class ChangeDetectionTask
        ADVISORY_FIELDS = %i[cvss_v2 cvss_v3 cvss_v4 published_date identifiers].freeze
        PACKAGE_FIELDS = %i[affected_range fixed_versions versions solution].freeze
        PACKAGE_LOOKUP_BATCH_SIZE = 5_000

        def self.execute(import_data, stored_advisories)
          new(import_data, stored_advisories).execute
        end

        # @param stored_advisories [StoredAdvisories] read for at least the advisories in import_data
        def initialize(import_data, stored_advisories)
          @import_data = import_data
          @stored_advisories = stored_advisories
        end

        # @return [Set<Array(String, String)>] keys of the advisories to scan, see StoredAdvisories.key
        def execute
          import_data.each_with_object(Set.new) do |data_object, changed|
            key = StoredAdvisories.key(data_object)
            existing = stored_advisories[key]

            if existing.nil? || advisory_changed?(data_object, existing) || affected_packages_changed?(data_object)
              changed << key
            elsif existing.scan_queued_at?
              changed << key
              unscanned << key
            end
          end
        end

        # @return [Set<Array(String, String)>] keys of unchanged advisories queued again because their last scan
        #   has not run. Their marker is kept, so the scan already queued can still clear it.
        def unscanned
          @unscanned ||= Set.new
        end

        private

        attr_reader :import_data, :stored_advisories

        # @note Invalid packages are left out, the ingestion drops them so they are never stored.
        def incoming_packages
          @incoming_packages ||= import_data.each_with_object({}.compare_by_identity) do |data_object, packages|
            existing = stored_advisories[StoredAdvisories.key(data_object)]
            next if existing.nil?

            packages[data_object] = data_object.affected_packages
              .map { |package_data| build_affected_package(package_data, existing) }
              .reject(&:invalid?)
          end
        end

        def existing_packages
          @existing_packages ||= advisory_id_batches
            .flat_map { |advisory_ids| stored_packages(advisory_ids) }
            .index_by { |package| upsert_key(package) }
        end

        # @note Whole advisories per batch, up to PACKAGE_LOOKUP_BATCH_SIZE incoming packages, keep each read an
        #   index range scan on pm_advisory_id. An advisory larger than the limit gets a batch of its own.
        def advisory_id_batches
          batches = []
          batch_size = PACKAGE_LOOKUP_BATCH_SIZE

          incoming_packages.each_value do |packages|
            next if packages.empty?

            if batch_size + packages.size > PACKAGE_LOOKUP_BATCH_SIZE
              batches << []
              batch_size = 0
            end

            batches.last << packages.first.pm_advisory_id
            batch_size += packages.size
          end

          batches
        end

        def stored_packages(advisory_ids)
          PackageMetadata::AffectedPackage
            .select(:pm_advisory_id, :purl_type, :package_name, :distro_version, *PACKAGE_FIELDS)
            .for_advisories(advisory_ids)
            .to_a
        end

        # @note Compared as database values, jsonb parsed, so CVSS vectors go through the CvssVector cast on both sides.
        def advisory_changed?(data_object, existing)
          incoming = PackageMetadata::Advisory.new(
            cvss_v2: data_object.cvss_v2,
            cvss_v3: data_object.cvss_v3,
            cvss_v4: data_object.cvss_v4,
            published_date: data_object.published_date,
            identifiers: data_object.identifiers
          )

          ADVISORY_FIELDS.any? do |field|
            type = PackageMetadata::Advisory.type_for_attribute(field)
            comparable(type, incoming[field]) != comparable(type, existing[field])
          end
        end

        # @note jsonb comes back from the database with its keys reordered, so it is compared parsed.
        def comparable(type, value)
          serialized = type.serialize(value)
          type.type == :jsonb ? type.deserialize(serialized) : serialized
        end

        # @note A package missing from the export is not a change, the upsert never deletes package rows.
        def affected_packages_changed?(data_object)
          incoming_packages[data_object].any? do |package|
            stored_package = existing_packages[upsert_key(package)]

            stored_package.nil? || package_values(package) != package_values(stored_package)
          end
        end

        def build_affected_package(package_data, advisory)
          PackageMetadata::AffectedPackage.new(
            advisory: advisory,
            purl_type: package_data.purl_type,
            package_name: AffectedPackageIngestionTask.normalized_name(package_data),
            distro_version: package_data.distro_version,
            affected_range: package_data.affected_range,
            fixed_versions: package_data.fixed_versions,
            versions: package_data.versions,
            solution: package_data.solution,
            overridden_advisory_fields: package_data.overridden_advisory_fields
          )
        end

        # @return [Array] the columns of i_affected_packages_unique_for_upsert, purl_type as its integer value
        def upsert_key(package)
          [package.pm_advisory_id, PackageMetadata::AffectedPackage.purl_types.fetch(package.purl_type),
            package.package_name, package.distro_version]
        end

        # @note Cast values, not database values: jsonb keys come back in a different order.
        def package_values(package)
          PACKAGE_FIELDS.map { |field| package[field] }
        end
      end
    end
  end
end
