# frozen_string_literal: true

module Mutations
  module GitlabSubscriptions
    module BudgetCaps
      module SpendProfiles
        # rubocop:disable GraphQL/GraphqlName -- This is a base mutation so name is not needed here
        class Base < BaseMutation
          include ResolvesSubscriptionTarget

          argument :namespace_path, GraphQL::Types::String,
            required: false,
            description: 'Path of the top-level group. Required on GitLab.com unless `organizationId` is given. ' \
              'Omit on GitLab Self-Managed and GitLab Dedicated.'

          argument :organization_id, ::Types::GlobalIDType[::Organizations::Organization],
            required: false,
            prepare: ->(global_id, _ctx) { global_id&.model_id },
            description: 'Global ID of the organization. GitLab.com only.'

          validates mutually_exclusive: [:namespace_path, :organization_id]

          field :spend_profile,
            ::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileType,
            null: true,
            description: 'Spend profile after the mutation.'

          private

          def call_customers_dot(namespace_path, organization_id)
            target = resolve_target(namespace_path, organization_id)
            authorize_mutation!(target)
            check_spend_profiles_feature_flag!(target.namespace)
            check_usage_rate_limit!(target.namespace)

            client = build_subscription_usage_client(target)
            result = yield client, target
            return { spend_profile: nil, errors: result[:errors] } unless result[:success]
            return { spend_profile: nil, errors: [] } unless result[:spendProfile]

            subscription_usage = build_subscription_usage(target, client)
            policy_subject = target.organization || subscription_usage

            spend_profile = build_spend_profile(result[:spendProfile], subscription_usage, policy_subject)

            { spend_profile: spend_profile, errors: [] }
          end

          def check_spend_profiles_feature_flag!(namespace)
            return if ::Feature.enabled?(:spend_profiles_graphql_api, namespace)

            raise_resource_not_available_error!('spend_profiles_graphql_api feature flag is disabled')
          end

          def build_subscription_usage(target, client)
            ::GitlabSubscriptions::SubscriptionUsage.new(
              subscription_target: target.type,
              subscription_usage_client: client,
              namespace: target.namespace
            )
          end

          def build_spend_profile(node, subscription_usage, policy_subject)
            ::GitlabSubscriptions::SubscriptionsUsage::BudgetCaps::SpendProfile.from_cdot(
              node, budget_caps: subscription_usage.budget_caps, declarative_policy_subject: policy_subject
            )
          end
        end
        # rubocop:enable GraphQL/GraphqlName
      end
    end
  end
end
