# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class DebianPackageType < BaseObject
      graphql_name 'ArtifactRegistryDebianPackage'
      description 'Debian package in an Artifact Registry repository.'

      # Never evaluated, for the reason MavenPackageType gives; declared so the type fails closed.
      authorize :read_artifact_registry

      include ::ArtifactRegistry::ExposesElementId

      exposes_element_id noun: 'package', milestone: '19.7'

      # A package owns no group or project to scope a token against.
      authorize_granular_token skip_reason: :parent_authorizes

      field :name, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Name of the Debian package.'

      field :versions_count, GraphQL::Types::Int,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Number of live versions of the package, counting a version once for each suite and ' \
          'architecture build. Null when Artifact Registry supplies no count.'

      field :last_downloaded_at, ::Types::TimeType,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Timestamp the package was last pulled. Null when it was never pulled.'

      field :versions,
        ::Types::ArtifactRegistry::VersionType.connection_type,
        null: true,
        resolver: ::Resolvers::ArtifactRegistry::VersionsResolver,
        connection_extension: ::Gitlab::Graphql::Extensions::ExternallyPaginatedArrayExtension,
        max_page_size: 20,
        experiment: { milestone: '19.7' },
        description: 'Versions of the package, one per suite and architecture build, ordered by publication date ' \
          'descending by default. ' \
          'Resolves at most once per package in a page, so one operation reads versions for ' \
          'up to 20 packages. ' \
          'Returns `null` for a package that is gone. Also `null` when Artifact Registry ' \
          'rejects the read: silently for a 401, 403, or 404, and alongside a top-level error ' \
          'for a 429, a 5xx, any other 4xx, or a 403 that names a namespace state.'
    end
  end
end
