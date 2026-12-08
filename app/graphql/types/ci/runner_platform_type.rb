# frozen_string_literal: true

module Types
  module Ci
    # rubocop: disable Graphql/AuthorizeTypes -- static platform list, no record to authorize
    class RunnerPlatformType < BaseObject
      graphql_name 'RunnerPlatform'

      field :architectures,
        Types::Ci::RunnerArchitectureType.connection_type,
        null: true,
        description: 'Runner architectures supported for the platform.'
      field :human_readable_name, GraphQL::Types::String, null: false,
        description: 'Human readable name of the runner platform.'
      field :name, GraphQL::Types::String, null: false,
        description: 'Name slug of the runner platform.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
