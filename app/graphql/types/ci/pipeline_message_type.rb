# frozen_string_literal: true

module Types
  module Ci
    # rubocop: disable Graphql/AuthorizeTypes
    class PipelineMessageType < BaseObject
      graphql_name 'PipelineMessage'

      authorize_granular_token parent_authorizes: :read_pipeline

      field :id, GraphQL::Types::ID, null: false,
        description: 'ID of the pipeline message.'

      field :content, GraphQL::Types::String, null: false,
        description: 'Content of the pipeline message.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
