# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registration requested in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    class PackageVersionKey < Data.define(:purl_type, :name, :version)
      # @param record [PackageMetadata::PublishedVersion]
      # @return [PackageVersionKey] the key that looks up the record
      def self.from_record(record)
        new(purl_type: record.purl_type, name: record.name, version: record.version)
      end

      # @note Every field is stored as a String, so keys compare equal to the ones built from rows
      #   and the query never sees a non-text value.
      # @param purl_type [String, Symbol] a key of Enums::Sbom.purl_types
      # @param name [String, Symbol]
      # @param version [String, Numeric]
      def initialize(purl_type:, name:, version:)
        super(purl_type: purl_type.to_s, name: name.to_s, version: version.to_s)
      end
    end
  end
end
