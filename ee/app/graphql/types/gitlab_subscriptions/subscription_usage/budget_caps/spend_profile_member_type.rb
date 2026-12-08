# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      module BudgetCaps
        class SpendProfileMemberType < BaseObject
          graphql_name 'GitlabSubscriptionSpendProfileMember'
          description 'Member of a spend profile.'

          authorize :read_subscription_usage
          authorize_granular_token parent_authorizes: :update_subscription_usage_cap

          field :user_id, ::Types::GlobalIDType[::User],
            null: false,
            description: 'Global ID of the member. Set even when the user no longer exists.'

          field :user, ::Types::UserType,
            null: true,
            description: 'Member of the spend profile. Null when the user no longer exists or you cannot see them.'

          def user_id
            ::Gitlab::GlobalId.build(model_name: ::User.name, id: object.entity_id)
          end

          def user
            ::Gitlab::Graphql::Loaders::BatchModelLoader.new(::User, object.entity_id.to_i).find
          end
        end
      end
    end
  end
end
