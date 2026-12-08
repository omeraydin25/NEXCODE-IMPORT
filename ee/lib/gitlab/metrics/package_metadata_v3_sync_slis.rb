# frozen_string_literal: true

module Gitlab
  module Metrics
    # Error rate of the v3 package metadata sync, one measurement per registry outcome.
    # See https://gitlab.com/gitlab-org/gitlab/-/work_items/643222.
    module PackageMetadataV3SyncSlis
      include Gitlab::Metrics::SliConfig

      sidekiq_enabled!

      SLI_NAME = :package_metadata_v3_sync

      # The v3 sync's tracked data types, listed here rather than read from the sync so
      # metrics stay outside the PMDB boundary. A spec keeps the two lists equal.
      DATA_TYPES = %w[malware_advisories licenses advisories].freeze

      class << self
        def initialize_slis!
          Gitlab::Metrics::Sli::ErrorRate.initialize_sli(SLI_NAME, possible_labels)
        end

        # @param data_type [String] one of {DATA_TYPES}
        # @param error [Boolean] whether the registry's sync failed
        # @return [void]
        def record(data_type:, error:)
          Gitlab::Metrics::Sli::ErrorRate[SLI_NAME].increment(labels: { data_type: data_type }, error: error)

          nil
        end

        private

        def possible_labels
          DATA_TYPES.map { |data_type| { data_type: data_type } }
        end
      end
    end
  end
end
