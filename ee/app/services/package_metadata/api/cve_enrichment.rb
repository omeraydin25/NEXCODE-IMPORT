# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # EPSS and known-exploit data for one CVE.
    class CveEnrichment < Data.define(:cve, :epss_score, :is_known_exploit)
      CVE_REGEX = ::PackageMetadata::CveEnrichment::CVE_REGEX

      # @param record [PackageMetadata::CveEnrichment]
      # @return [API::CveEnrichment]
      def self.from_record(record)
        new(cve: record.cve, epss_score: record.epss_score, is_known_exploit: record.is_known_exploit)
      end
    end
  end
end
