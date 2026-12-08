# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # A package PMDB holds licenses for. Built by API::LicenseReader.
    #
    # @!attribute [r] purl_type
    #   @return [String] a key of Enums::Sbom.purl_types
    # @!attribute [r] name
    #   @return [String]
    class Package
      attr_reader :purl_type, :name

      # @param record [PackageMetadata::Package]
      # @param reader [API::LicenseReader] the reader that resolves the package's license IDs
      def initialize(record, reader)
        @record = record
        @reader = reader
        @purl_type = record.purl_type
        @name = record.name
      end

      # @param version [String]
      # @return [API::LicenseSet, nil] nil when PMDB has no licenses for the version
      def licenses_for(version)
        @reader.license_set(@record.license_ids_for(version: version))
      end

      # @param version [String, nil]
      # @return [Boolean]
      def version_known?(version)
        @record.version_known?(version: version)
      end
    end
  end
end
