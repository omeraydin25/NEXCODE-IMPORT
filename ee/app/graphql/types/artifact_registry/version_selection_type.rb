# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class VersionSelectionType < BaseObject
      graphql_name 'ArtifactRegistryVersionSelection'
      description 'First versions of a package that match the filters, read for a bulk delete.'

      # Never evaluated: the repository field's `skip_type_authorization` empties this first.
      authorize :read_artifact_registry

      include ::ArtifactRegistry::ExposesSelection

      exposes_selection noun: 'versions', node_type: ::Types::ArtifactRegistry::VersionType, milestone: '19.7'

      authorize_granular_token skip_reason: :parent_authorizes
    end
  end
end
