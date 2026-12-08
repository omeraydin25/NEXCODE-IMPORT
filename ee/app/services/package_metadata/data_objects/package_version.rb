# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module DataObjects
    class PackageVersion
      MAX_RELEASE_DATE = Time.utc(10_000).to_i - 1

      # @param data [Hash] one NDJSON line from the package_versions export
      # @param purl_type [String] the purl type of the sync configuration
      # @return [PackageVersion]
      # @raise [ArgumentError] when the line is not an object or #initialize rejects it
      def self.create(data, purl_type)
        raise ArgumentError, 'line is not a JSON object' unless data.is_a?(Hash)

        new(**data.transform_keys(&:to_sym).merge(purl_type: purl_type))
      end

      attr_reader :purl_type, :name, :version, :published_at

      # @param purl_type [String]
      # @param name [String] stored in purl canonical form, so it matches sbom_components
      # @param version [String]
      # @param release_date [String, Integer, nil] Unix seconds before year 10000
      # @raise [ArgumentError] when name or version is not UTF-8 text without null bytes, or release_date is invalid
      # @todo Store state after GA, so withdrawn and removed versions are not reported as published:
      #   https://gitlab.com/gitlab-org/gitlab/-/work_items/639688
      def initialize(purl_type:, name:, version:, release_date: nil, **_unknown_fields)
        unless text?(name) && text?(version)
          raise ArgumentError, 'name and version must be valid UTF-8 text without null bytes'
        end

        @purl_type = purl_type
        @name = ::Sbom::PackageUrl::Normalizer.normalize_name(type: purl_type, text: name)
        @version = version
        # TODO: decide whether a bad or pre-1970 release_date should store the version with no published_at:
        # https://gitlab.com/gitlab-org/gitlab/-/work_items/643294
        @published_at = parse_release_date(release_date) unless release_date.nil?
      end

      private

      # @param value [Object]
      # @return [Boolean] true for a valid UTF-8 String without null bytes
      def text?(value)
        value.is_a?(String) && value.valid_encoding? && value.exclude?("\0")
      end

      # @param release_date [Integer, String] Unix seconds
      # @return [ActiveSupport::TimeWithZone]
      # @raise [ArgumentError] if it is not digits only or is in year 10000 or later
      def parse_release_date(release_date)
        digits = release_date.to_s
        raise ArgumentError, "release_date is not a digit string: #{release_date}" unless digits.match?(/\A\d+\z/)

        seconds = Integer(digits, 10)
        raise ArgumentError, "release_date out of range: #{release_date}" if seconds > MAX_RELEASE_DATE

        Time.zone.at(seconds)
      end
    end
  end
end
