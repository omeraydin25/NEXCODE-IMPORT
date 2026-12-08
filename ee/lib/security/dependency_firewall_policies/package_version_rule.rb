# frozen_string_literal: true

module Security
  module DependencyFirewallPolicies
    class PackageVersionRule < Rule
      RANGE_CONSTRAINT = /(?:[<>]=?|=)\s*v?\d[0-9A-Za-z.+_~-]*/
      VALID_RANGE = /\A\s*#{RANGE_CONSTRAINT}(?:(?:\s*,\s*|\s+)#{RANGE_CONSTRAINT})*\s*\z/
      VALID_EXACT_VERSION = /\A[0-9A-Za-z][^\s*,]*\z/
      WILDCARD_SEGMENT = /(?:\A|[.,\s<>=])[xX](?:[.,\s]|\z)/
      ANY_VERSION = '*'
      WILDCARD_SUFFIX = '.*'
      WILDCARD_PREFIX_START = /\Av?\d/
      LEADING_V = /\Av(?=\d)/

      # @param version [String] a denied entry's version
      # @return [Boolean] whether the entry is a range rather than an exact version
      def self.range?(version)
        version.lstrip.start_with?('<', '>', '=')
      end

      # @param version [String] a denied entry's version
      # @return [Boolean] whether the entry uses a * wildcard
      def self.wildcard?(version)
        version.include?(ANY_VERSION)
      end

      # @param version [String]
      # @return [Boolean] whether the version is *, or a concrete version prefix followed by .*, such as 1.3.*
      def self.valid_wildcard?(version)
        return true if version == ANY_VERSION
        return false unless version.end_with?(WILDCARD_SUFFIX)

        prefix = version.delete_suffix(WILDCARD_SUFFIX)
        WILDCARD_PREFIX_START.match?(prefix) && !prefix.end_with?('.') && valid_exact_version?(prefix)
      end

      # @param range [String]
      # @return [Boolean] whether every comparison in the range is well formed
      def self.valid_range?(range)
        VALID_RANGE.match?(range) && !WILDCARD_SEGMENT.match?(range)
      end

      # @param version [String]
      # @return [Boolean] whether the version is concrete, without spaces, commas or wildcards
      def self.valid_exact_version?(version)
        VALID_EXACT_VERSION.match?(version) && !WILDCARD_SEGMENT.match?(version)
      end

      # @param dialect [String] a semver_dialects package type
      # @param range [String] a range that passed valid_range?
      # @return [SemverDialects::Interval]
      # @raise [SemverDialects::Error] when the dialect cannot parse the range
      def self.parse_range(dialect, range)
        SemverDialects::IntervalParser.parse(dialect, range.tr(',', ' ').gsub(/([<>]=?|=)\s*v?(?=\d)/, '\1'))
      end

      def apply(package, **)
        return unless package_version_rule?

        entry = denied.find { |e| e[:name] == package[:name] && version_matches?(e[:version], package) }
        return result(ACTION_ALLOWED) unless entry

        result(ACTION_DENIED, details: ({ reason: entry[:reason] } if entry[:reason].present?))
      end

      private

      # @param entry_version [String]
      # @param package [Hash] with :purl_type and :version
      # @return [Boolean]
      # @note Fails closed: a malformed range or wildcard, or a version that cannot be compared, counts as a match.
      def version_matches?(entry_version, package)
        return wildcard_matches?(entry_version, package[:version]) if self.class.wildcard?(entry_version)
        return entry_version == package[:version] unless self.class.range?(entry_version)
        return false if package[:version].blank?
        return true unless self.class.valid_range?(entry_version) && self.class.valid_exact_version?(package[:version])

        in_range?(entry_version, package)
      rescue SemverDialects::Error
        true
      end

      # @param wildcard [String]
      # @param version [String, nil]
      # @return [Boolean]
      # @note Fails closed like ranges: a malformed wildcard, or a version that is not concrete, counts as a match.
      def wildcard_matches?(wildcard, version)
        return true if wildcard == ANY_VERSION
        return false if version.blank?
        return true unless self.class.valid_wildcard?(wildcard) && self.class.valid_exact_version?(version)

        prefix = wildcard.delete_suffix(WILDCARD_SUFFIX).sub(LEADING_V, '')
        bare_version = version.sub(LEADING_V, '')
        bare_version == prefix || bare_version.start_with?("#{prefix}.")
      end

      # @param range [String]
      # @param package [Hash] with :purl_type and :version
      # @return [Boolean]
      # @raise [SemverDialects::Error] when the range or the version cannot be parsed for the package type
      def in_range?(range, package)
        dialect = ::Enums::Sbom.semver_dialects_purl_type(package[:purl_type])
        interval_set = SemverDialects::IntervalSet.new
        interval_set.add(self.class.parse_range(dialect, range))

        version = SemverDialects.parse_version(dialect, package[:version])
        interval_set.overlaps_with?(SemverDialects::Interval.from_version(version))
      end
    end
  end
end
