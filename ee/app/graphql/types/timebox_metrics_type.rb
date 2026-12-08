# frozen_string_literal: true

module Types
  # rubocop: disable Graphql/AuthorizeTypes
  class TimeboxMetricsType < BaseObject
    graphql_name 'TimeboxMetrics'
    description 'Represents measured stats metrics for timeboxes'

    authorize_granular_token parent_authorizes: :read_milestone

    field :count, GraphQL::Types::Int, null: false, description: 'Count metric.'

    field :weight, GraphQL::Types::Int, null: false, description: 'Weight metric.'
  end
  # rubocop: enable Graphql/AuthorizeTypes
end
