# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    class AdvisorySyncStateEnum < BaseEnum
      graphql_name 'PackageMetadataAdvisorySyncState'
      description 'Advisory sync state of the instance for a package type.'

      value 'DISABLED', value: 'disabled',
        description: 'Administrator did not enable the package type.'
      value 'SYNCING', value: 'syncing',
        description: 'Package type is enabled, but the instance has no synced advisory data for it yet, ' \
          'or a full sync is in progress.'
      value 'READY', value: 'ready',
        description: 'Package type is enabled, and the instance has synced advisory data for it.'
    end
  end
  # rubocop: enable Gitlab/BoundedContexts
end
