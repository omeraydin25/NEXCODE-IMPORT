# frozen_string_literal: true

module Resolvers
  module Ai
    module Catalog
      class ItemsResolver < BaseResolver
        include LooksAhead
        include ::Ai::Catalog::ItemPolicyPreloading

        description 'AI Catalog items.'

        type ::Types::Ai::Catalog::ItemInterface.connection_type, null: false

        argument :item_type, ::Types::Ai::Catalog::ItemTypeEnum,
          required: false,
          description: 'Type of items to retrieve.'

        argument :item_types, [::Types::Ai::Catalog::ItemTypeEnum],
          required: false,
          description: 'Types of items to retrieve.'

        argument :search, GraphQL::Types::String,
          required: false,
          description: 'Search items by name and description.'

        argument :sort, ::Types::Ai::Catalog::ItemsSortEnum,
          required: false,
          default_value: :catalog_priority,
          description: 'Sort order of items.'

        def resolve_with_lookahead(**args)
          items = ::Ai::Catalog::ItemsFinder.new(current_user, params: args).execute

          apply_lookahead(items)
        end
      end
    end
  end
end
