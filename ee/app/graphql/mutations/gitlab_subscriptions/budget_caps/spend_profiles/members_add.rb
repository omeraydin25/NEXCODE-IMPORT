# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      module SpendProfiles
        class MembersAdd < Base
          graphql_name 'SpendProfileMembersAdd'

          authorize_granular_token permissions: :update_subscription_usage_cap,
            boundaries: [
              { boundary_argument: :namespace_path, boundary_type: :group },
              { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
            ]

          MAX_USER_IDS = 200

          description 'Adds users to a spend profile. If a user is in another spend profile, the request fails ' \
            'and lists them in `memberErrors`, unless `moveFromOtherProfiles` is true. ' \
            'When `errors` is not empty, no user was added. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns a resource not available error.'

          argument :id, GraphQL::Types::String,
            required: true,
            description: 'ID of the spend profile.'

          argument :user_ids, [::Types::GlobalIDType[::User]],
            required: true,
            validates: { length: { minimum: 1, maximum: ::Types::BaseArgument::MAX_ARRAY_SIZE } },
            description: "Global IDs of the users to add, at most #{MAX_USER_IDS}. On GitLab.com, the users must " \
              'be members of the top-level group, or of the organization when `organizationId` is given.'

          argument :move_from_other_profiles, GraphQL::Types::Boolean,
            required: false,
            default_value: false,
            validates: { allow_null: false },
            description: 'Indicates whether to move users who are in another spend profile. ' \
              'When false, the request fails and lists them in `memberErrors`.'

          field :added_members,
            [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberType],
            null: true,
            description: 'Users added to the spend profile, including moved users. Null if the request failed.'

          field :already_members,
            [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberType],
            null: true,
            description: 'Users already in the spend profile. Null if the request failed.'

          field :moved_members,
            [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMovedMemberType],
            null: true,
            description: 'Users moved from another spend profile, with the spend profile each came from. ' \
              'Null if the request failed.'

          field :member_errors,
            [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberErrorType],
            null: false,
            description: 'Users who could not be added, and why. When not empty, no user was added.'

          def resolve(id:, user_ids:, move_from_other_profiles:, namespace_path: nil, organization_id: nil)
            result = users_by_id = subscription_usage = policy_subject = nil

            payload = call_customers_dot(namespace_path, organization_id) do |client, target|
              validate_user_ids_limit!(user_ids)

              users_by_id = find_users!(user_ids.map { |gid| gid.model_id.to_i }.uniq, target)
              subscription_usage = build_subscription_usage(target, client)
              policy_subject = target.organization || subscription_usage

              result = client.add_spend_profile_members(
                id: id,
                entity_ids: users_by_id.keys.map(&:to_s),
                move_from_other_profiles: move_from_other_profiles
              )
            end

            payload.merge(members_payload(result, users_by_id, subscription_usage, policy_subject))
          end

          private

          def validate_user_ids_limit!(user_ids)
            return if user_ids.size <= MAX_USER_IDS

            raise Gitlab::Graphql::Errors::ArgumentError, "Cannot add more than #{MAX_USER_IDS} users at once"
          end

          # @return [Hash{Integer => User}] the users, in request order
          def find_users!(user_ids, target)
            users_by_id = ::User.id_in(user_ids).limit(user_ids.size).index_by(&:id)
            validate_users_exist!(user_ids, users_by_id)

            if target.organization
              validate_organization_membership!(user_ids, target.organization)
            elsif target.namespace
              validate_namespace_membership!(user_ids, target.namespace)
            end

            user_ids.index_with { |user_id| users_by_id[user_id] }
          end

          def validate_users_exist!(user_ids, users_by_id)
            missing_ids = user_ids.reject { |user_id| users_by_id.key?(user_id) }
            return if missing_ids.empty?

            raise Gitlab::Graphql::Errors::ArgumentError, "Users not found: #{global_ids(missing_ids)}"
          end

          def validate_namespace_membership!(user_ids, namespace)
            eligible_ids = namespace.gitlab_duo_eligible_user_ids(user_ids: user_ids)
            non_member_ids = user_ids.reject { |user_id| eligible_ids.include?(user_id) }
            return if non_member_ids.empty?

            raise Gitlab::Graphql::Errors::ArgumentError,
              "Users are not part of the namespace: #{global_ids(non_member_ids)}"
          end

          def validate_organization_membership!(user_ids, organization)
            member_ids = organization.users.id_in(user_ids).select(:id).map(&:id)
            non_member_ids = user_ids - member_ids
            return if non_member_ids.empty?

            raise Gitlab::Graphql::Errors::ArgumentError,
              "Users are not part of the organization: #{global_ids(non_member_ids)}"
          end

          def global_ids(user_ids)
            user_ids.map { |user_id| ::Gitlab::GlobalId.as_global_id(user_id, model_name: 'User').to_s }.join(', ')
          end

          def members_payload(result, users_by_id, subscription_usage, policy_subject)
            {
              added_members: members_for(result[:addedEntityIds], policy_subject),
              already_members: members_for(result[:alreadyMemberEntityIds], policy_subject),
              moved_members: result[:movedMembers]&.map do |member|
                {
                  **user_fields(member[:entityId], users_by_id),
                  previous_spend_profile:
                    build_spend_profile(member[:previousSpendProfile], subscription_usage, policy_subject)
                }
              end,
              member_errors: Array(result[:memberErrors]).map do |member_error|
                current_spend_profile = member_error[:currentSpendProfile]

                {
                  **user_fields(member_error[:entityId], users_by_id),
                  reason: member_error_reason(member_error[:reason]),
                  message: member_error[:message],
                  current_spend_profile: current_spend_profile && build_spend_profile(current_spend_profile,
                    subscription_usage, policy_subject)
                }
              end
            }
          end

          def member_error_reason(reason)
            enum = ::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileMemberErrorReasonEnum

            enum.values.key?(reason) ? reason : enum::OTHER
          end

          def members_for(entity_ids, policy_subject)
            entity_ids&.map do |entity_id|
              ::GitlabSubscriptions::SubscriptionsUsage::BudgetCaps::SpendProfileMember.new(
                entity_id: entity_id, declarative_policy_subject: policy_subject
              )
            end
          end

          def user_fields(entity_id, users_by_id)
            {
              user_id: ::Gitlab::GlobalId.build(model_name: 'User', id: entity_id),
              user: users_by_id[entity_id.to_i]
            }
          end
        end
      end
    end
  end
end
