# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module DataStore
    class PackageVersions
      include Transaction

      PARTITIONED_PURL_TYPES = %w[gem maven npm pypi].freeze
      LOGGED_INVALID_VERSIONS_LIMIT = 10
      MAX_ROWS_PER_STATEMENT = 1_000

      # @param data_objects [Enumerable<DataObjects::PackageVersion>] one slice of the export
      # @return [void]
      def self.upsert(data_objects)
        new(data_objects).upsert
      end

      # @param data_objects [Enumerable<DataObjects::PackageVersion>]
      def initialize(data_objects)
        @data_objects = data_objects.to_a
      end

      # @note Skips purl types without a partition and invalid rows, and logs each skip.
      # @return [void]
      def upsert
        versions = valid_versions
        return if versions.empty?

        pm_transaction do
          versions.each_slice(MAX_ROWS_PER_STATEMENT) { |batch| upsert_batch(batch) }
        end
        nil
      end

      private

      attr_reader :data_objects

      # @param batch [Array<PackageMetadata::PublishedVersion>] at most MAX_ROWS_PER_STATEMENT rows
      # @return [void]
      def upsert_batch(batch)
        ::PackageMetadata::PublishedVersion.upsert_all(
          batch.map { |version| version.attributes.slice('purl_type', 'name', 'version', 'published_at') },
          unique_by: %i[purl_type name version],
          returning: false,
          on_duplicate: Arel.sql(<<~SQL.squish)
            published_at = excluded.published_at, updated_at = excluded.updated_at
            WHERE excluded.published_at IS NOT NULL
              AND pm_published_versions.published_at IS DISTINCT FROM excluded.published_at
          SQL
        )
      end

      # @return [Array<PackageMetadata::PublishedVersion>] one valid row per purl type, name and version
      def valid_versions
        partitioned = data_objects.select { |object| PARTITIONED_PURL_TYPES.include?(object.purl_type.to_s) }
        log_skipped('Skipped package versions for a purl type without a partition', data_objects - partitioned)

        valid, invalid = partitioned.map { |object| build_version(object) }.partition(&:valid?)
        log_skipped('Skipped invalid package versions', invalid, invalid_versions: invalid_details(invalid))

        valid.each_with_object({}) do |version, latest|
          key = [version.purl_type, version.name, version.version]
          latest[key] = version unless version.published_at.nil? && latest[key]
        end.values
      end

      # @param object [DataObjects::PackageVersion]
      # @return [PackageMetadata::PublishedVersion] an unsaved row
      def build_version(object)
        ::PackageMetadata::PublishedVersion.new(
          purl_type: object.purl_type,
          name: object.name,
          version: object.version,
          published_at: object.published_at
        )
      end

      # @param versions [Array<PackageMetadata::PublishedVersion>] invalid rows
      # @return [Array<Hash>] up to LOGGED_INVALID_VERSIONS_LIMIT names, versions and errors
      def invalid_details(versions)
        versions.first(LOGGED_INVALID_VERSIONS_LIMIT).map do |version|
          { name: version.name.to_s.truncate(255), version: version.version.to_s.truncate(255),
            errors: version.errors.to_hash }
        end
      end

      # @param message [String]
      # @param records [Array<#purl_type>] the skipped records
      # @param details [Hash] extra log fields
      # @return [void]
      def log_skipped(message, records, **details)
        return if records.empty?

        Gitlab::AppJsonLogger.info(
          Labkit::Fields::CLASS_NAME => self.class.name,
          message: message,
          count: records.size,
          purl_types: records.map { |record| record.purl_type.to_s }.uniq,
          **details
        )
      end
    end
  end
end
