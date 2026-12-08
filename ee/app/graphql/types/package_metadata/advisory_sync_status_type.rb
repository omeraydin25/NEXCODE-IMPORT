# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    # rubocop: disable Graphql/AuthorizeTypes -- authorization is handled in the advisory sync status resolver
    class AdvisorySyncStatusType < BaseObject
      graphql_name 'PackageMetadataAdvisorySyncStatus'
      description 'Advisory sync status of the instance.'

      # One for each value of the sync state enum.
      MAX_STATUS_FILTERS = 3

      authorize_granular_token parent_authorizes: :read_metadata

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :purl_types, [Types::PackageMetadata::AdvisorySyncType],
        null: false, scopes: AI_WORKFLOW_SCOPES,
        description: 'Advisory sync of each package type that has advisory exports, sorted by package type.' do
        argument :status, [Types::PackageMetadata::AdvisorySyncStateEnum],
          required: false,
          validates: { length: { maximum: MAX_STATUS_FILTERS } },
          description: "Return only the package types with these sync states. Maximum is #{MAX_STATUS_FILTERS}."
      end
      field :synced_recently, GraphQL::Types::Boolean,
        null: false, scopes: AI_WORKFLOW_SCOPES,
        description: 'Indicates whether the newest advisory data of the enabled package types ' \
          'is at most 2 hours old. The advisory export runs every hour. False when no package type has synced data.'

      def purl_types(status: nil)
        return object[:purl_types] if status.nil?

        object[:purl_types].select { |sync| status.include?(sync[:status]) }
      end
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
  # rubocop: enable Gitlab/BoundedContexts
end
