# frozen_string_literal: true

module Types
  # rubocop: disable Gitlab/BoundedContexts -- this namespace is already established, embedding it deeper into another namespace would make things inconsistent.
  module PackageMetadata
    # rubocop: disable Graphql/AuthorizeTypes -- authorization will be handled by the parent type
    class AffectedPackageType < BaseObject
      graphql_name 'PackageMetadataAffectedPackage'
      description 'Package that a security advisory affects, with the affected versions and the fix.'

      authorize_granular_token parent_authorizes: :read_metadata

      def self.authorization_scopes
        super + [:ai_workflows]
      end

      field :package_name, GraphQL::Types::String,
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Name of the affected package.'

      field :purl_type, GraphQL::Types::String,
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Package URL (PURL) type of the affected package, such as `npm`, `maven`, or `deb`.'

      field :affected_range, GraphQL::Types::String,
        null: false,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Range of the affected versions of the package, such as `<8.0.0`.'

      field :fixed_versions, [GraphQL::Types::String],
        null: true,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Versions of the package that fix the vulnerability.'

      field :solution, GraphQL::Types::String,
        null: true,
        method: :solution_text,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Remediation for the affected package.'

      field :distro_version, GraphQL::Types::String,
        null: true,
        scopes: AI_WORKFLOW_SCOPES,
        description: 'Operating system distribution of the affected package, such as `debian 12`. ' \
          'Null for packages that are not operating system packages.'

      def distro_version
        object.distro_version.presence
      end
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
  # rubocop: enable Gitlab/BoundedContexts
end
