# frozen_string_literal: true

module Mutations
  module Ai
    module Catalog
      module ItemConsumer
        class VariableInputType < ::Types::BaseInputObject
          graphql_name 'AiCatalogItemConsumerVariableInput'
          description 'Attributes for a variable of an AI catalog item configuration.'

          argument :destroy, GraphQL::Types::Boolean,
            required: false,
            description: 'Set to true to delete the variable.'
          argument :id, ::Types::GlobalIDType[::Ai::Catalog::ItemConsumerVariable],
            required: false,
            description: 'ID of the variable to update or destroy. Omit to create one.'
          argument :key, GraphQL::Types::String,
            required: false,
            validates: { allow_null: false, length: { maximum: 255 } },
            description: 'Name of the variable. Maximum 255 characters.'
          argument :masked, GraphQL::Types::Boolean,
            required: false,
            validates: { allow_null: false },
            description: 'Masks the value in job logs. Default is true for new variables.'
          argument :value, GraphQL::Types::String,
            required: false,
            validates: { allow_null: false },
            description: 'Value of the variable. Omit to keep the current value.'
        end
      end
    end
  end
end
