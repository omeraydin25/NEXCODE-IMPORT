# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class ListCountType < ::Types::BaseObject
      graphql_name 'ArtifactRegistryListCount'
      description 'Number of rows an Artifact Registry list returns under its filters, counted up to 1,000.'

      authorize :read_artifact_registry

      authorize_granular_token skip_reason: :parent_authorizes

      field :count, GraphQL::Types::Int,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Number of matching rows, from 0 to 1,000.'

      field :has_more, GraphQL::Types::Boolean,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Indicates more rows match than `count`, which stops at 1,000.'
    end
  end
end
