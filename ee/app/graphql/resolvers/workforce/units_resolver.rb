# frozen_string_literal: true

module Resolvers
  module Workforce
    class UnitsResolver < BaseResolver
      type ::Types::Workforce::UnitType.connection_type, null: true

      extras [:lookahead]

      argument :type, GraphQL::Types::String,
        required: true,
        description: 'Unit type to filter by.'

      def resolve(lookahead:, **)
        # Keyed by every argument, pagination included, so aliased fields with different pages do not share a batch.
        ::Gitlab::Graphql::Loaders::Workforce::UnitsLoader.new(context, object, **lookahead.arguments)
      end
    end
  end
end
