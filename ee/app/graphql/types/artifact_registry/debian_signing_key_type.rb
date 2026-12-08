# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class DebianSigningKeyType < BaseObject
      graphql_name 'ArtifactRegistryDebianSigningKey'
      description 'Debian signing key of an Artifact Registry namespace. Debian repositories select their keys ' \
        'from it.'

      # A signing key reaches the schema as a bare value object with no policy class, so dropping the
      # `skip_type_authorization` of a field above it would raise in `DeclarativePolicy.class_for`,
      # a 500, not a 403. Declared so the type states it.
      authorize :read_artifact_registry

      include ::ArtifactRegistry::ExposesElementId

      exposes_element_id noun: 'signing key', milestone: '19.7'

      # A signing key owns no group or project to scope a token against.
      authorize_granular_token skip_reason: :parent_authorizes

      field :name, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Name of the signing key, unique among the Debian keys of the namespace.'

      field :algorithm, ::Types::ArtifactRegistry::DebianSigningKeyAlgorithmEnum,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Algorithm of the signing key.'

      field :fingerprint, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'OpenPGP v4 fingerprint of the signing key, as 40 uppercase hexadecimal characters.'

      field :default, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates the key is the default of the namespace. A new Debian repository created ' \
          'without a key selects the default.'

      field :repositories_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of Debian repositories that use the signing key, including deleted ' \
          'repositories Artifact Registry has not purged yet.'
    end
  end
end
