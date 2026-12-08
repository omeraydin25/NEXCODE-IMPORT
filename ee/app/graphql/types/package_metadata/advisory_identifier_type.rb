# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    # rubocop: disable Graphql/AuthorizeTypes -- authorization will be handled by the parent type
    class AdvisoryIdentifierType < BaseObject
      graphql_name 'PackageMetadataAdvisoryIdentifier'
      description 'Represents an identifier for a package metadata advisory.'

      authorize_granular_token parent_authorizes: :read_metadata

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :type, GraphQL::Types::String,
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Type of identifier (for example, CVE, CWE, OSVDB, USN).'

      field :name, GraphQL::Types::String,
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Human-readable name of the identifier.'

      field :value, GraphQL::Types::String,
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Value of the identifier, for matching purposes.'

      field :url, GraphQL::Types::String,
        null: true,
        scopes: AI_WORKFLOW_SCOPES,
        description: "URL of the identifier's documentation."
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
  # rubocop: enable Gitlab/BoundedContexts
end
