# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      module SpendProfiles
        class Delete < Base
          graphql_name 'SpendProfileDelete'

          authorize_granular_token permissions: :update_subscription_usage_cap,
            boundaries: [
              { boundary_argument: :namespace_path, boundary_type: :group },
              { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
            ]

          description 'Deletes a spend profile. The default spend profile cannot be deleted. ' \
            'When CustomersDot rejects a delete, the reason is returned in `errors`. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns a `spend_profiles_graphql_api feature flag is disabled` error.'

          field :spend_profile,
            ::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileType,
            null: true,
            description: 'Deleted spend profile.'

          argument :id, GraphQL::Types::String,
            required: true,
            description: 'ID of the spend profile.'

          def resolve(id:, namespace_path: nil, organization_id: nil)
            call_customers_dot(namespace_path, organization_id) do |client|
              client.delete_spend_profile(id: id)
            end
          end
        end
      end
    end
  end
end
