# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    # rubocop: disable Graphql/AuthorizeTypes -- authorization is handled in the advisory sync status resolver
    class AdvisorySyncType < BaseObject
      graphql_name 'PackageMetadataAdvisorySync'
      description 'Advisory sync of the instance for a package type.'

      authorize_granular_token parent_authorizes: :read_metadata

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :last_synced_at, Types::TimeType,
        null: true, scopes: AI_WORKFLOW_SCOPES,
        description: 'Timestamp of the newest advisory data that the instance synced for the package type. ' \
          'Null when the instance has no synced advisory data for the package type, or a full sync is in progress.'
      field :purl_type, GraphQL::Types::String,
        null: false, scopes: AI_WORKFLOW_SCOPES,
        description: 'Package URL (PURL) type, such as `npm`, `maven`, or `deb`.'
      field :status, Types::PackageMetadata::AdvisorySyncStateEnum,
        null: false, scopes: AI_WORKFLOW_SCOPES,
        description: 'Advisory sync state of the package type.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
  # rubocop: enable Gitlab/BoundedContexts
end
