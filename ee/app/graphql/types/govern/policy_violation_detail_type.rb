# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Plain hash on a policy; the policy's parent resolver authorizes.
    class PolicyViolationDetailType < BaseObject
      graphql_name 'GovernPolicyViolationDetail'
      description 'Context path a policy rule constrains.'

      authorize_granular_token skip_reason: :parent_authorizes

      field :path, GraphQL::Types::String,
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Dotted context path the rule checks.'

      field :expected, GraphQL::Types::JSON, # rubocop:disable Graphql/JSONType -- the compliant value takes any JSON type the setting does
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Compliant value for the path. Null when the rule names none.'
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
