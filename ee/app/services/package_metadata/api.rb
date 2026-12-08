# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registration requested in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  # The read boundary of PMDB. Code outside PackageMetadata reads PMDB data through this module and
  # gets value objects back, never records or row IDs, so PMDB can later move behind a service.
  module API
    MAX_PACKAGE_VERSIONS = 1_000

    # PMDB couldn't answer, for example on a database timeout. The caller decides whether to fail
    # open or closed; the database error is the cause.
    Error = Class.new(StandardError)

    # Only the transient conditions. Any other database error is a defect and raises as it is, so the
    # caller can't mistake it for missing data.
    TRANSIENT_DATABASE_ERRORS = [
      ActiveRecord::QueryAborted,
      ActiveRecord::ConnectionNotEstablished
    ].freeze

    class << self
      # @param keys [Array<API::PackageVersionKey>]
      # @return [Array<API::PackageVersion>] one per distinct key, in request order
      # @raise [ArgumentError] if over MAX_PACKAGE_VERSIONS distinct keys or a purl type is unknown
      # @raise [API::Error] on a database timeout or lost connection
      def package_versions(keys)
        keys = keys.uniq
        validate_package_version_keys!(keys)

        found = keys.group_by(&:purl_type).flat_map do |purl_type, keys_for_type|
          DataStore::Queries::PublishedVersions
            .published_versions(purl_type, keys_for_type.map { |key| [key.name, key.version] })
            .to_a
        end
        records_by_key = found.index_by { |record| PackageVersionKey.from_record(record) }
        pending_purl_types = sync_pending_purl_types(keys.reject { |key| records_by_key.key?(key) })

        keys.map do |key|
          PackageVersion.from_lookup(key, records_by_key[key], sync_pending: pending_purl_types.include?(key.purl_type))
        end
      rescue *TRANSIENT_DATABASE_ERRORS => e
        raise Error, "Package versions lookup failed: #{e.class}"
      end

      # @note Public advisories for vulnerability scanning, loaded in batches to bound memory.
      # @param components [Array<#purl_type, #name>]
      # @yieldparam batch [Array<API::AffectedPackage>]
      # @return [Enumerator] when no block is given
      def each_affected_package_batch(components)
        return enum_for(__method__, components) unless block_given?

        affected_packages_scope(components).each_batch do |batch|
          yield batch.map { |record| AffectedPackage.from_record(record) }
        end
      end

      # @note Public advisories for one package, for the Dependency Firewall.
      # @param name [String]
      # @param purl_type [String] a key of Enums::Sbom.purl_types
      # @return [Array<API::AffectedPackage>]
      def affected_packages_for_package(name:, purl_type:)
        component = Hashie::Mash.new(name: name, purl_type: purl_type)

        affected_packages_scope([component]).map { |record| AffectedPackage.from_record(record) }
      end

      # @note Malware advisories that are not withdrawn, loaded in batches to bound memory.
      # @param components [Array<#purl_type, #name>] names in purl canonical form
      # @yieldparam batch [Array<API::MalwareAffectedPackage>]
      # @return [Enumerator] when no block is given
      def each_malware_affected_package_batch(components)
        return enum_for(__method__, components) unless block_given?

        ::PackageMetadata::MalwareAffectedPackage.for_occurrences(components).with_advisory.each_batch do |batch|
          yield batch.map { |record| MalwareAffectedPackage.from_record(record) }
        end
      end

      # @note Malware ranges without their advisories, for flagging dependency list rows.
      # @param components [Array<#purl_type, #name>] names in purl canonical form
      # @return [Array<API::MalwareAffectedPackage>] each with a nil malware_advisory
      def active_malware_affected_packages(components)
        ::PackageMetadata::MalwareAffectedPackage.for_occurrences(components).active.map do |record|
          MalwareAffectedPackage.from_record(record, with_advisory: false)
        end
      end

      # @note Malware advisories that flag one package version, for the Dependency Firewall.
      # @param name [String]
      # @param purl_type [String] a key of Enums::Sbom.purl_types
      # @param version [String, nil] nil matches every version
      # @return [Array<API::MalwareAffectedPackage>]
      def malware_affected_packages_for_package(name:, purl_type:, version:)
        ::PackageMetadata::MalwareAdvisoriesFinder
          .new(name: name, purl_type: purl_type, version: version)
          .execute
          .map { |record| MalwareAffectedPackage.from_record(record) }
      end

      # @param cves [Array<String>]
      # @return [Array<API::CveEnrichment>] one per CVE found
      def cve_enrichments(cves)
        ::PackageMetadata::CveEnrichment.by_cves(cves).map { |record| CveEnrichment.from_record(record) }
      end

      # @param timestamp [Time]
      # @param purl_types [Array<String>]
      # @return [Boolean] whether public or malware advisories for any of the purl types synced since timestamp
      def advisories_synced_since?(timestamp, purl_types)
        ::PackageMetadata::Checkpoint.for_finding_advisories.with_purl_types(purl_types).synced_since(timestamp.to_i).any?
      end

      # @return [Hash{String => Integer}] the last synced advisory sequence per purl type
      def advisory_sync_status
        ::PackageMetadata::Checkpoint.advisory_purl_type_sequences
      end

      # @return [API::LicenseReader] a reader to keep for one license scan
      def license_reader
        LicenseReader.new
      end

      private

      def affected_packages_scope(components)
        ::PackageMetadata::AffectedPackage.for_occurrences(components).with_advisory
      end

      # @param keys [Array<API::PackageVersionKey>] distinct keys
      # @return [void]
      # @raise [ArgumentError] if over MAX_PACKAGE_VERSIONS keys or a purl type is unknown
      def validate_package_version_keys!(keys)
        if keys.size > MAX_PACKAGE_VERSIONS
          raise ArgumentError, "At most #{MAX_PACKAGE_VERSIONS} package versions per call, got #{keys.size}"
        end

        unknown_purl_types = keys.map(&:purl_type).uniq.reject { |type| ::Enums::Sbom.purl_types.key?(type) }
        return if unknown_purl_types.empty?

        raise ArgumentError, "Unknown purl types: #{unknown_purl_types.join(', ')}"
      end

      # @param missing_keys [Array<API::PackageVersionKey>] keys PMDB doesn't have
      # @return [Array<String>] their purl types whose package versions sync hasn't finished
      def sync_pending_purl_types(missing_keys)
        return [] if missing_keys.empty?

        DataStore::Queries::Checkpoints.package_versions_sync_pending_purl_types(missing_keys.map(&:purl_type).uniq)
      end
    end
  end
end
