# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class RpmSigningKeyType < BaseObject
      graphql_name 'ArtifactRegistryRpmSigningKey'
      description 'RPM signing key of an Artifact Registry namespace. RPM repositories select their keys from it.'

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
        description: 'Name of the signing key, unique among the RPM keys of the namespace.'

      field :algorithm, ::Types::ArtifactRegistry::RpmSigningKeyAlgorithmEnum,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Algorithm of the signing key.'

      field :fingerprint, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'OpenPGP v4 fingerprint of the signing key, as 40 uppercase hexadecimal characters.'

      field :public_key, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'ASCII-armored OpenPGP public key of the signing key.'

      field :default, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates the key is the default of the namespace. A new RPM repository created ' \
          'without a key selects the default.'

      field :repositories_count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of RPM repositories that select the key as primary or secondary. Includes deleted ' \
          'repositories until the purger removes them. The key cannot be deleted while the count is above zero.'
    end
  end
end
