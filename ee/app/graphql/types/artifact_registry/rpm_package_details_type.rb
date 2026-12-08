# frozen_string_literal: true

module Types
  module ArtifactRegistry
    # The RPM arm of ArtifactRegistryPackageDetails (see PackageDetailsType); adds no field, keeps symmetry.
    #
    # rubocop: disable Graphql/AuthorizeTypes -- inherited from the parent's
    # `authorize :read_artifact_registry`; the cop reads only this class body
    class RpmPackageDetailsType < ::Types::ArtifactRegistry::RpmPackageType
      graphql_name 'ArtifactRegistryRpmPackageDetails'
      description 'A single RPM package in an Artifact Registry repository, returned by the by-ID package read.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
