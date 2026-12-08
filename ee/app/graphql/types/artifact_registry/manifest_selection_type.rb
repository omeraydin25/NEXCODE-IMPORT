# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class ManifestSelectionType < BaseObject
      graphql_name 'ArtifactRegistryManifestSelection'
      description 'First manifests of an image that match the filters, read for a bulk delete.'

      # Never evaluated: the repository field's `skip_type_authorization` empties this first.
      authorize :read_artifact_registry

      include ::ArtifactRegistry::ExposesSelection

      exposes_selection noun: 'manifests', node_type: ::Types::ArtifactRegistry::ManifestType, milestone: '19.7'

      authorize_granular_token skip_reason: :parent_authorizes
    end
  end
end
