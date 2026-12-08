# frozen_string_literal: true

module Types
  module WorkItems
    # rubocop: disable Graphql/AuthorizeTypes -- aggregates of a collection that is already authorized
    class ConnectionTotalsType < BaseObject
      graphql_name 'WorkItemConnectionTotals'
      description 'Totals of a work item collection, computed together in one database query'

      authorize_granular_token parent_authorizes: :read_work_item

      field :count, GraphQL::Types::Int, null: false,
        description: 'Total count of the collection. Returns limit + 1 for counts greater than the limit.'

      field :weight, GraphQL::Types::BigInt, null: true,
        description: 'Total weight of the collection, encoded as a string. Returns `null` when weights are ' \
          'not available or the collection has more items than the limit.'
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
