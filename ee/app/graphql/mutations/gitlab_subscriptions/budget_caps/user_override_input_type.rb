# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      class UserOverrideInputType < Types::BaseInputObject
        graphql_name 'BudgetCapUserOverrideInput'
        description 'Input for a per-user budget cap override.'

        argument :user_id,
          ::Types::GlobalIDType[::User],
          required: false,
          description: 'Global ID of the user. Exactly one of `userId` or `username` must be provided.'

        argument :username, GraphQL::Types::String,
          required: false,
          validates: { allow_blank: false },
          experiment: { milestone: '19.5' },
          description: 'Username of the user. Exactly one of `userId` or `username` must be provided.'

        validates exactly_one_of: [:user_id, :username]

        argument :cap, GraphQL::Types::Float,
          required: false,
          validates: { numericality: { greater_than_or_equal_to: 0 }, allow_null: false },
          description: 'Budget cap amount for the user. At least one of `cap` or `dailyCap` must be provided. ' \
            'When omitted, the user\'s existing cap is left unchanged.'

        argument :enabled, GraphQL::Types::Boolean,
          required: false,
          default_value: true,
          validates: { allow_null: false },
          description: 'Whether the budget cap is enabled for the user. Applies only together with `cap`.'

        argument :daily_cap, GraphQL::Types::Float,
          required: false,
          validates: { numericality: { greater_than_or_equal_to: 0 }, allow_null: false },
          experiment: { milestone: '19.7' },
          description: 'Budget cap amount for the user per UTC calendar day. ' \
            'When omitted, the user\'s existing daily cap is left unchanged.'

        argument :daily_enabled, GraphQL::Types::Boolean,
          required: false,
          default_value: true,
          validates: { allow_null: false },
          experiment: { milestone: '19.7' },
          description: 'Indicates whether the daily budget cap is enabled for the user. ' \
            'Applies only together with `dailyCap`.'

        validates at_least_one_of: [:cap, :daily_cap]
      end
    end
  end
end
