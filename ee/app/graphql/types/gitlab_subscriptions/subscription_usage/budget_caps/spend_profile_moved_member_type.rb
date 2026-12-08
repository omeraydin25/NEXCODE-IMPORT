# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      module BudgetCaps
        # rubocop: disable Graphql/AuthorizeTypes -- Hash object; the mutation and the nested types authorize
        class SpendProfileMovedMemberType < BaseObject
          graphql_name 'GitlabSubscriptionSpendProfileMovedMember'
          description 'User moved into a spend profile from another spend profile.'

          authorize_granular_token parent_authorizes: :update_subscription_usage_cap

          field :user_id, ::Types::GlobalIDType[::User],
            null: false,
            description: 'Global ID of the user. Set even when the user no longer exists.'

          field :user, ::Types::UserType,
            null: true,
            description: 'User who was moved. Null if the user no longer exists.'

          field :previous_spend_profile, SpendProfileType,
            null: false,
            description: 'Spend profile the user was in before the move.'
        end
        # rubocop: enable Graphql/AuthorizeTypes
      end
    end
  end
end
