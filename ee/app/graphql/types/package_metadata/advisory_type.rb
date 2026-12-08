# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    # rubocop: disable Graphql/AuthorizeTypes -- authorization will be handled in the resolver
    class AdvisoryType < BaseObject
      graphql_name 'PackageMetadataAdvisory'
      description 'Represents a security advisory from package metadata sources.'

      authorize_granular_token permissions: :read_metadata, boundary: :instance, boundary_type: :instance

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :advisory_xid, GraphQL::Types::String,
        null: false, scopes: AI_WORKFLOW_SCOPES, description: 'External ID of the advisory.'
      field :affected_packages, [Types::PackageMetadata::AffectedPackageType],
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Packages that the advisory affects, with the affected versions and the fix.'
      field :created_at, Types::TimeType,
        null: false, scopes: AI_WORKFLOW_SCOPES, description: 'Timestamp when the advisory was created.'
      field :cve, GraphQL::Types::String,
        null: true, scopes: AI_WORKFLOW_SCOPES, description: 'CVE identifier if applicable.'
      # rubocop: disable GraphQL/ExtractType -- cvss_v2 and cvss_v3 are separate columns in the database
      field :cvss_v2, GraphQL::Types::String,
        null: true, scopes: AI_WORKFLOW_SCOPES, description: 'CVSS v2 vector string.'
      field :cvss_v3, GraphQL::Types::String,
        null: true, scopes: AI_WORKFLOW_SCOPES, description: 'CVSS v3 vector string.'
      # rubocop: enable GraphQL/ExtractType
      field :description, GraphQL::Types::String,
        null: true, scopes: AI_WORKFLOW_SCOPES, description: 'Description of the advisory.'
      field :id, GraphQL::Types::ID,
        null: false, scopes: AI_WORKFLOW_SCOPES, description: 'ID of the advisory.'
      field :identifiers, [Types::PackageMetadata::AdvisoryIdentifierType],
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Additional identifiers for the advisory.'
      field :published_date, Types::DateType,
        null: false, scopes: AI_WORKFLOW_SCOPES, description: 'Date when the advisory was published.'
      field :source_xid, Types::PackageMetadata::AdvisorySourceEnum,
        null: false, scopes: AI_WORKFLOW_SCOPES, description: 'Source of the advisory.'
      field :title, GraphQL::Types::String,
        null: true, scopes: AI_WORKFLOW_SCOPES, description: 'Title of the advisory.'
      field :updated_at, Types::TimeType,
        null: false, scopes: AI_WORKFLOW_SCOPES, description: 'Timestamp when the advisory was last updated.'
      field :urls, [GraphQL::Types::String],
        null: true, scopes: AI_WORKFLOW_SCOPES, description: 'Related URLs for the advisory.'

      # @note AffectedPackage#solution_text removes the '*' fixed version from the record in memory.
      #   Calling it first makes fixedVersions the same in any field order.
      def affected_packages
        object.affected_packages.each(&:solution_text)
      end
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
  # rubocop: enable Gitlab/BoundedContexts
end
