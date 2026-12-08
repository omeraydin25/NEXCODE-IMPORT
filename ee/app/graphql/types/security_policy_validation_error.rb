# frozen_string_literal: true

module Types
  # rubocop: disable Graphql/AuthorizeTypes
  class SecurityPolicyValidationError < BaseObject
    graphql_name 'SecurityPolicyValidationError'
    description 'Security policy validation error'

    authorize_granular_token parent_authorizes: :update_security_policy

    field :field, GraphQL::Types::String, null: false, description: 'Error field.'
    field :index, GraphQL::Types::Int, null: true, description: 'Index of the errored action.'
    field :level, GraphQL::Types::String, null: false, description: 'Error level.'
    field :message, GraphQL::Types::String, null: false, description: 'Error message.'
    field :title, GraphQL::Types::String, null: true, description: 'Error title.'
  end
  # rubocop: enable Graphql/AuthorizeTypes
end
