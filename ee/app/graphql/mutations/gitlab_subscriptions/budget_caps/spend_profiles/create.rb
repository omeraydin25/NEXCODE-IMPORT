# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      module SpendProfiles
        class Create < Base
          graphql_name 'SpendProfileCreate'

          authorize_granular_token permissions: :update_subscription_usage_cap,
            boundaries: [
              { boundary_argument: :namespace_path, boundary_type: :group },
              { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
            ]

          description 'Creates a spend profile. With `isDefault: true`, creates the default spend profile, ' \
            'which applies to users who are not in any other spend profile. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns a `Resource not available` error.'

          argument :name, GraphQL::Types::String,
            required: true,
            description: 'Name of the spend profile. Must be unique in the subscription or instance.'

          argument :shared_cap, GraphQL::Types::Float,
            required: false,
            validates: { numericality: { greater_than_or_equal_to: 0 }, allow_null: true },
            description: 'Cap on the credits the members of the spend profile use together.'

          argument :shared_cap_enabled, GraphQL::Types::Boolean,
            required: true,
            description: 'Indicates whether the shared cap is enabled.'

          argument :is_default, GraphQL::Types::Boolean,
            required: false,
            default_value: false,
            validates: { allow_null: false },
            description: 'Indicates whether to create the default spend profile. Cannot be changed later.'

          def resolve(
            name:, shared_cap_enabled:, is_default:, shared_cap: nil, namespace_path: nil, organization_id: nil
          )
            call_customers_dot(namespace_path, organization_id) do |client|
              client.create_spend_profile(
                name: name, shared_cap: shared_cap, shared_cap_enabled: shared_cap_enabled, is_default: is_default
              )
            end
          end
        end
      end
    end
  end
end
