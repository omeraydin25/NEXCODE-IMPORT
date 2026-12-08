# frozen_string_literal: true

module Types
  module ArtifactRegistry
    # The Go arm of ArtifactRegistryPackageDetails (see PackageDetailsType). It adds nothing to
    # the list element yet: Go has no dist-tags, version selection or matching-versions count.
    # It exists so the by-ID read has a Go member in the union.
    #
    # rubocop: disable Graphql/AuthorizeTypes -- inherited from the parent's
    # `authorize :read_artifact_registry`; the cop reads only this class body
    class GoPackageDetailsType < ::Types::ArtifactRegistry::GoPackageType
      graphql_name 'ArtifactRegistryGoPackageDetails'
      description 'Single Go module in an Artifact Registry repository, returned by the by-ID package read.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
