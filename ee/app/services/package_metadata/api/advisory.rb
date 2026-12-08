# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # A public security advisory.
    #
    # @!attribute identifiers [Array<Hash>] with string keys 'type', 'name', 'value' and 'url'
    # @!attribute cvss_v2 [CvssSuite::Cvss2, nil]
    # @!attribute cvss_v3 [CvssSuite::Cvss3, CvssSuite::Cvss31, nil]
    # @!attribute cvss_v4 [CvssSuite::Cvss40, nil]
    class Advisory < Data.define(:advisory_xid, :source_xid, :title, :description, :identifiers, :urls, :cvss_v2,
      :cvss_v3, :cvss_v4)
      CVSS_MEMBERS = %i[cvss_v2 cvss_v3 cvss_v4].freeze

      # @note Keeps the CVSS vectors as stored and parses them on read, so callers that drop most
      #   rows after a range match don't parse every row's vectors.
      # @param record [PackageMetadata::Advisory]
      # @return [API::Advisory]
      def self.from_record(record)
        vectors = CVSS_MEMBERS.index_with { |name| record.read_attribute_before_type_cast(name) }

        new(**record.slice(*(members - CVSS_MEMBERS)).symbolize_keys, **vectors)
      end

      # @param urls [String] a PostgreSQL array literal, such as "{url1,url2}"
      # @return [Array<String>]
      def self.deserialize_urls(urls)
        ::PackageMetadata::Advisory.type_for_attribute('urls').deserialize(urls)
      end

      CVSS_MEMBERS.each do |name|
        define_method(name) { ::PackageMetadata::Advisory.type_for_attribute(name).cast(super()) }
      end
    end
  end
end
