# frozen_string_literal: true

module Security
  module DependencyFirewall
    class FetchPackageMaliciousService
      def initialize(name:, purl_type:, version:)
        @name = name
        @purl_type = purl_type
        @version = version
      end

      # @return [Array<Hash{Symbol => PackageMetadata::API::MalwareAdvisory}>] one `{ advisory: }` per match
      def execute
        PackageMetadata::API # rubocop:disable Gitlab/PackageMetadataBoundary -- Reviewed PMDB reader, through PackageMetadata::API
          .malware_affected_packages_for_package(name: name, purl_type: purl_type, version: version)
          .map { |affected_package| { advisory: affected_package.malware_advisory } }
      end

      private

      attr_reader :name, :purl_type, :version
    end
  end
end
