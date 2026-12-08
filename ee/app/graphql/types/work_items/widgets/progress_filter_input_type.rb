# frozen_string_literal: true

module Types
  module WorkItems
    module Widgets
      class ProgressFilterInputType < BaseInputObject
        graphql_name 'ProgressFilterInput'

        argument :greater_than_or_equal_to, GraphQL::Types::Int,
          required: false,
          validates: { numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 } },
          description: 'Minimum progress of the work item, inclusive. Must be between 0 and 100.'

        argument :less_than_or_equal_to, GraphQL::Types::Int,
          required: false,
          validates: { numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 } },
          description: 'Maximum progress of the work item, inclusive. Must be between 0 and 100.'

        validates at_least_one_of: [:greater_than_or_equal_to, :less_than_or_equal_to]
      end
    end
  end
end
