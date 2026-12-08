# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      module SpendProfiles
        class Update < Base
          graphql_name 'SpendProfileUpdate'

          authorize_granular_token permissions: :update_subscription_usage_cap,
            boundaries: [
              { boundary_argument: :namespace_path, boundary_type: :group },
              { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
            ]

          description 'Updates a spend profile, including the default one. ' \
            'Arguments that are not passed are left unchanged. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns a `spend_profiles_graphql_api feature flag is disabled` error.'

          argument :id, GraphQL::Types::String,
            required: true,
            description: 'ID of the spend profile.'

          argument :name, GraphQL::Types::String,
            required: false,
            validates: { allow_null: false },
            description: 'Name of the spend profile. Must be unique in the subscription or instance.'

          argument :shared_cap, GraphQL::Types::Float,
            required: false,
            validates: { numericality: { greater_than_or_equal_to: 0 }, allow_null: true },
            description: 'Cap on the credits the members of the spend profile use together. ' \
              'Pass null to clear the cap, allowed only when `sharedCapEnabled` is false.'

          argument :shared_cap_enabled, GraphQL::Types::Boolean,
            required: false,
            validates: { allow_null: false },
            description: 'Indicates whether the shared cap is enabled.'

          def resolve(id:, namespace_path: nil, organization_id: nil, **attributes)
            # Not at_least_one_of: its validator drops nulls, so it would reject a lone sharedCap: null.
            if attributes.empty?
              raise Gitlab::Graphql::Errors::ArgumentError,
                'At least one of [name, sharedCap, sharedCapEnabled] arguments is required.'
            end

            call_customers_dot(namespace_path, organization_id) do |client|
              client.update_spend_profile(id: id, **attributes)
            end
          end
        end
      end
    end
  end
end
