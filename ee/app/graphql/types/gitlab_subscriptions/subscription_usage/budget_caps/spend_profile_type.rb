# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      module BudgetCaps
        class SpendProfileType < BaseObject
          graphql_name 'GitlabSubscriptionSpendProfile'
          description 'Spend profile: a set of users who share one cap on GitLab Credits.'

          authorize :read_subscription_usage
          authorize_granular_token parent_authorizes: :update_subscription_usage_cap

          field :id, GraphQL::Types::String, null: false, # rubocop: disable GraphQL/FieldMethod -- Do not wrap the result with a global ID
            description: 'ID of the spend profile.'

          field :name, GraphQL::Types::String,
            null: false,
            description: 'Name of the spend profile, unique within the subscription or instance.'

          # rubocop:disable GraphQL/ExtractType -- flat structure matches CDot API contract
          field :shared_cap, GraphQL::Types::Float,
            null: true,
            description: 'Cap on the credits the members of the spend profile use together. ' \
              'Null when no cap is set.'

          field :shared_cap_enabled, GraphQL::Types::Boolean,
            null: false,
            description: 'Indicates whether the shared cap is enabled.'

          field :shared_credits_used, GraphQL::Types::Float,
            null: true,
            description: 'GitLab Credits the members of the spend profile used together in the current calendar ' \
              'month (UTC), the amount the shared cap is checked against.'
          # rubocop:enable GraphQL/ExtractType

          field :is_default, GraphQL::Types::Boolean,
            null: false,
            description: 'Indicates whether the spend profile is the default one, which applies to users ' \
              'who are not in any other spend profile.'

          field :members_count, GraphQL::Types::Int,
            null: true,
            description: 'Number of members of the spend profile, including users who left the group or ' \
              'instance but are still in the spend profile. Null for the default spend profile.'

          field :members,
            ::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberType.connection_type,
            connection_extension: ::Gitlab::Graphql::Extensions::ExternallyPaginatedArrayExtension,
            null: true,
            method: :fetch_members,
            description: 'Members of the spend profile. Empty for the default spend profile. ' \
              'Can be requested for one spend profile per query. ' \
              "Returns at most #{::GitlabSubscriptions::SubscriptionsUsage::BudgetCaps::CDOT_MAX_PAGE_SIZE} " \
              'members per page.' do
            argument :user_ids, [::Types::GlobalIDType[::User]],
              required: false,
              validates: { length: { maximum: ::Types::BaseArgument::MAX_ARRAY_SIZE } },
              description: "Filter members to specific users (maximum is #{::Types::BaseArgument::MAX_ARRAY_SIZE})."

            # CustomersDot returns members for one spend profile per request. The default one makes no call.
            extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1, enabled: ->(profile) { !profile.is_default }
          end

          def id
            object.id
          end
        end
      end
    end
  end
end
