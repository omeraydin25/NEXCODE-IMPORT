# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      module SpendProfiles
        class MembersRemove < Base
          graphql_name 'SpendProfileMembersRemove'

          authorize_granular_token permissions: :update_subscription_usage_cap,
            boundaries: [
              { boundary_argument: :namespace_path, boundary_type: :group },
              { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
            ]

          MAX_USER_IDS = 500

          description 'Removes users from a spend profile. Removed users count against the default spend profile, ' \
            'if there is one. The users do not need to exist or be members of the top-level group, so users ' \
            'who left can be removed. When `errors` is not empty, no user was removed. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns a resource not available error.'

          argument :id, GraphQL::Types::String,
            required: true,
            description: 'ID of the spend profile.'

          argument :user_ids, [::Types::GlobalIDType[::User]],
            required: true,
            validates: { length: { minimum: 1, maximum: MAX_USER_IDS } },
            description: "Global IDs of the users to remove, at most #{MAX_USER_IDS}."

          field :removed_members,
            [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberType],
            null: true,
            description: 'Users removed from the spend profile. Null if the request failed.'

          field :not_members,
            [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberType],
            null: true,
            description: 'Users not in the spend profile. The default spend profile has no members, ' \
              'so every user given for it is listed here. Null if the request failed.'

          def resolve(id:, user_ids:, namespace_path: nil, organization_id: nil)
            result = policy_subject = nil

            payload = call_customers_dot(namespace_path, organization_id) do |client, target|
              policy_subject = target.organization || build_subscription_usage(target, client)
              result = client.remove_spend_profile_members(
                id: id, entity_ids: user_ids.map { |gid| gid.model_id.to_i.to_s }.uniq
              )
            end

            payload.merge(members_payload(result, policy_subject))
          end

          private

          def members_payload(result, policy_subject)
            {
              removed_members: members_for(result[:removedEntityIds], policy_subject),
              not_members: members_for(result[:notMemberEntityIds], policy_subject)
            }
          end

          def members_for(entity_ids, policy_subject)
            entity_ids&.map do |entity_id|
              ::GitlabSubscriptions::SubscriptionsUsage::BudgetCaps::SpendProfileMember.new(
                entity_id: entity_id, declarative_policy_subject: policy_subject
              )
            end
          end
        end
      end
    end
  end
end
