# frozen_string_literal: true

module Types
  module Ai
    module Catalog
      class ItemConsumerVariableType < ::Types::BaseObject
        graphql_name 'AiCatalogItemConsumerVariable'
        description 'Variable set on an AI catalog item configuration, passed to the flow when it runs.'

        authorize :read_ai_catalog_item_consumer_variable
        authorize_granular_token permissions: :read_ai_catalog_item_consumer_variable,
          boundaries: [
            { boundary: :project, boundary_type: :project },
            { boundary: :group, boundary_type: :group }
          ]

        field :created_at, ::Types::TimeType,
          null: false,
          description: 'Timestamp of when the variable was created.'
        field :id, ::Types::GlobalIDType[::Ai::Catalog::ItemConsumerVariable],
          null: false,
          description: 'ID of the variable.'
        field :key, GraphQL::Types::String,
          null: false,
          description: 'Name of the variable.'
        field :masked, GraphQL::Types::Boolean,
          null: false,
          description: 'Indicates the value is masked in job logs.'
        field :updated_at, ::Types::TimeType,
          null: false,
          description: 'Timestamp of when the variable was last updated.'
        field :value, GraphQL::Types::String,
          null: true,
          description: 'Value of the variable. Returns `null` for masked variables.'

        def self.authorized?(object, context)
          super(object.item_consumer, context)
        end

        def value
          object.value unless object.masked?
        end
      end
    end
  end
end
