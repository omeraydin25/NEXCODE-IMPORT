# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registration requested in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module DataStore
    module Queries
      # Sync checkpoint reads, internal to the PMDB boundary: only PackageMetadata::API calls them.
      module Checkpoints
        module_function

        # @note A purl type PMDB stores and syncs is pending until a full package versions sync has
        #   finished: it has no checkpoint yet, or a snapshot is partway through (the first one, or a
        #   later refresh). A purl type PMDB doesn't store, or whose sync is turned off in the
        #   application settings, is never pending: no sync will fill it.
        # @param purl_types [Array<String>] keys of Enums::Sbom.purl_types
        # @return [Array<String>] the given purl types whose package versions sync is pending
        def package_versions_sync_pending_purl_types(purl_types)
          synced = purl_types &
            ::PackageMetadata::DataStore::PackageVersions::PARTITIONED_PURL_TYPES &
            ::PackageMetadata::SyncConfiguration.permitted_purl_types
          return [] if synced.empty?

          synced - ::PackageMetadata::Checkpoint.full_sync_finished_purl_types('package_versions', 'v3', synced)
        end
      end
    end
  end
end
