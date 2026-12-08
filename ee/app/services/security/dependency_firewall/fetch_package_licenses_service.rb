# frozen_string_literal: true

module Security
  module DependencyFirewall
    class FetchPackageLicensesService
      include Gitlab::Utils::StrongMemoize

      def initialize(name:, purl_type:, version:)
        @name = name
        @purl_type = purl_type
        @version = version
      end

      # @return [Array<Hash{Symbol => String, nil}>]
      def execute
        fetched_licenses.filter_map { |license| map_license(license) }
      end

      # @return [Hash{Symbol => Boolean}]
      def coverage
        {
          package_found: package.present?,
          version_found: package.present? && package.version_known?(version),
          license_known: fetched_licenses.none? { |license| unknown_license?(license) }
        }
      end

      private

      attr_reader :name, :purl_type, :version

      # @return [Hashie::Mash]
      def component
        Hashie::Mash.new(name: name, purl_type: purl_type, version: version, path: nil)
      end

      # @return [Array<Hash>]
      def fetched_licenses
        ::Gitlab::LicenseScanning::PackageLicenses
          .new(components: [component], project: nil)
          .fetch
          .flat_map { |result| result.fetch(:licenses, []) }
      end
      strong_memoize_attr :fetched_licenses

      # @return [PackageMetadata::API::Package, nil]
      def package
        ::PackageMetadata::API.license_reader.packages_for([component]).first # rubocop:disable Gitlab/PackageMetadataBoundary -- Reviewed PMDB reader, through PackageMetadata::API
      end
      strong_memoize_attr :package

      def map_license(license)
        spdx_identifier = license[:spdx_identifier]

        return if spdx_identifier.blank?
        return if unknown_license?(license)

        { spdx_identifier: spdx_identifier, name: license[:name], url: license[:url] }
      end

      # @param license [Hash]
      # @return [Boolean]
      def unknown_license?(license)
        license[:spdx_identifier] == ::Gitlab::LicenseScanning::PackageLicenses::UNKNOWN_LICENSE[:spdx_identifier]
      end
    end
  end
end
