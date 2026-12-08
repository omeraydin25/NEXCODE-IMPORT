# frozen_string_literal: true

module Types
  module Packages
    class PackageDependencyLinkType < BaseObject
      graphql_name 'PackageDependencyLink'
      description 'Represents a package dependency link'
      authorize :read_package

      field :dependency, Types::Packages::PackageDependencyType, null: true, description: 'Dependency.'
      field :dependency_type, Types::Packages::PackageDependencyTypeEnum, null: false, description: 'Dependency type.'
      field :id, ::Types::GlobalIDType[::Packages::DependencyLink], null: false,
        description: 'ID of the dependency link.'
      field :metadata, Types::Packages::DependencyLinkMetadataType, null: true, description: 'Dependency link metadata.'

      # NOTE: This method must be kept in sync with the union
      # type: `Types::Packages::DependencyLinkMetadata`.
      #
      # `Types::Packages::DependencyLinkMetadata.resolve_type(metadata, ctx)` must never raise.
      def metadata
        # Parents must preload `nuget_metadatum` to avoid N+1 queries, as `PackageDetailsType#dependency_links` does.
        object.nuget_metadatum if object.package.nuget?
      end

      def dependency
        ::Gitlab::Graphql::Loaders::BatchModelLoader.new(::Packages::Dependency, object.dependency_id).find
      end
    end
  end
end
