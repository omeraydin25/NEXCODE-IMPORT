# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      module BudgetCaps
        # rubocop: disable Graphql/AuthorizeTypes -- Hash object; the mutation and the nested types authorize
        class SpendProfileMemberErrorType < BaseObject
          graphql_name 'GitlabSubscriptionSpendProfileMemberError'
          description 'User who could not be added to a spend profile, and why.'

          authorize_granular_token parent_authorizes: :update_subscription_usage_cap

          field :user_id, ::Types::GlobalIDType[::User],
            null: false,
            description: 'Global ID of the user. Set even when the user no longer exists.'

          field :user, ::Types::UserType,
            null: true,
            description: 'User who could not be added. Null if the user no longer exists.'

          field :reason, SpendProfileMemberErrorReasonEnum,
            null: false,
            description: 'Reason the user could not be added.'

          field :message, GraphQL::Types::String,
            null: false,
            description: 'Message explaining why the user could not be added.'

          field :current_spend_profile, SpendProfileType,
            null: true,
            description: 'Spend profile the user is already in. Null unless the user is in another spend profile.'
        end
        # rubocop: enable Graphql/AuthorizeTypes
      end
    end
  end
end
