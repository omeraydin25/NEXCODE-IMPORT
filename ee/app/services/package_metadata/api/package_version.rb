# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registration requested in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # @!attribute published_at [Time, nil] nil unless status is :found
    # @!attribute status [Symbol] :found; :sync_pending when PMDB doesn't have the version and the
    #   purl type's package versions sync hasn't finished; otherwise :unknown when PMDB doesn't have
    #   the version or its publish date
    class PackageVersion < Data.define(:purl_type, :name, :version, :published_at, :status)
      # @param key [PackageVersionKey] the package version looked up
      # @param record [PackageMetadata::PublishedVersion, nil] its row, or nil when PMDB doesn't have it
      # @param sync_pending [Boolean] whether the purl type's package versions sync hasn't finished
      # @return [PackageVersion]
      def self.from_lookup(key, record, sync_pending:)
        published_at = record&.published_at
        status =
          if published_at then :found
          elsif record.nil? && sync_pending then :sync_pending
          else :unknown
          end

        new(**key.to_h, published_at: published_at, status: status)
      end
    end
  end
end
