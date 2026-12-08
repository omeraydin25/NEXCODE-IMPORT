# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class RpmPackageType < BaseObject
      graphql_name 'ArtifactRegistryRpmPackage'
      description 'RPM package in an Artifact Registry repository.'

      # Never evaluated, for the reason MavenPackageType gives; declared so the type fails closed.
      authorize :read_artifact_registry

      include ::ArtifactRegistry::ExposesElementId

      exposes_element_id noun: 'package', milestone: '19.7'

      # A package owns no group or project to scope a token against.
      authorize_granular_token skip_reason: :parent_authorizes

      field :name, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Name of the RPM package.'

      field :versions_count, GraphQL::Types::Int,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Number of versions of the package, one per built RPM file, as `versions` lists them.'

      field :last_downloaded_at, ::Types::TimeType,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Timestamp the package was last pulled. Null when it was never pulled.'

      field :versions,
        ::Types::ArtifactRegistry::VersionType.connection_type,
        null: true,
        resolver: ::Resolvers::ArtifactRegistry::RpmVersionsResolver,
        connection_extension: ::Gitlab::Graphql::Extensions::ExternallyPaginatedArrayExtension,
        max_page_size: 20,
        experiment: { milestone: '19.7' },
        description: 'Versions of the package, ordered by publication date descending by default. ' \
          'One version per built RPM file, so a version built for several architectures or releases ' \
          'appears more than once. ' \
          'Resolves at most once per package in a page, so one operation reads versions for ' \
          'up to 20 packages. ' \
          'Returns `null` for a package that is gone. Also `null` when Artifact Registry ' \
          'rejects the read: silently for a 401, 403, or 404, and alongside a top-level error ' \
          'for a 429, a 5xx, any other 4xx, or a 403 that names a namespace state.'
    end
  end
end
