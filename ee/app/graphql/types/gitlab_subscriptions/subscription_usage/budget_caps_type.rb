# frozen_string_literal: true

module Types
  module GitlabSubscriptions
    module SubscriptionUsage
      class BudgetCapsType < BaseObject
        graphql_name 'GitlabSubscriptionBudgetCaps'
        description 'Budget cap controls for a subscription.'

        include ::Gitlab::Graphql::Authorize::AuthorizeResource

        authorize :read_subscription_usage

        # rubocop:disable GraphQL/ExtractType -- flat structure matches CDot API contract
        field :subscription_cap, GraphQL::Types::Float,
          null: true,
          description: 'Maximum budget cap for the subscription.'

        field :subscription_cap_enabled, GraphQL::Types::Boolean,
          null: true,
          description: 'Whether the subscription-level budget cap is enabled.'

        field :flat_user_cap, GraphQL::Types::Float,
          null: true,
          description: 'Default per-user budget cap applied to all users.'

        field :flat_user_cap_enabled, GraphQL::Types::Boolean,
          null: true,
          description: 'Whether the flat per-user budget cap is enabled.'

        field :daily_cap, GraphQL::Types::Float,
          null: true,
          experiment: { milestone: '19.7' },
          description: 'Default per-user budget cap per UTC calendar day, applied to all users.'

        field :daily_cap_enabled, GraphQL::Types::Boolean,
          null: true,
          experiment: { milestone: '19.7' },
          description: 'Indicates whether the default per-user daily budget cap is enabled.'
        # rubocop:enable GraphQL/ExtractType

        field :user_overrides,
          ::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::UserOverrideType
            .connection_type,
          connection_extension:
            Gitlab::Graphql::Extensions::
              ExternallyPaginatedArrayExtension,
          null: true,
          description: 'Per-user budget cap overrides. ' \
            'CDot returns a maximum of 20 overrides per page.' do
          argument :user_ids,
            [::Types::GlobalIDType[::User]],
            required: false,
            description: 'Filter overrides to specific users.'
        end

        # rubocop:disable GraphQL/ExtractType -- matches the CDot budgetControls fields
        field :spend_profiles,
          [::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileType],
          null: true,
          experiment: { milestone: '19.7' },
          description: 'Spend profiles of the subscription (on GitLab.com) or instance ' \
            '(on GitLab Self-Managed and GitLab Dedicated). ' \
            'Sorted with the default spend profile first, then alphabetically by name. ' \
            'Returns null when budget caps are not enabled for the subscription. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns null and a `spend_profiles_graphql_api feature flag is disabled` error.'

        field :spend_profile,
          ::Types::GitlabSubscriptions::SubscriptionUsage::BudgetCaps::SpendProfileType,
          null: true,
          experiment: { milestone: '19.7' },
          extras: [:lookahead],
          description: 'Spend profile of the subscription (on GitLab.com) or instance ' \
            '(on GitLab Self-Managed and GitLab Dedicated). ' \
            'Returns null when no spend profile has the ID, or budget caps are not enabled for the subscription. ' \
            'Can be requested once per query. ' \
            'Available only when the `spend_profiles_graphql_api` feature flag is enabled. ' \
            'When disabled, returns null and a `spend_profiles_graphql_api feature flag is disabled` error.' do
          argument :id, GraphQL::Types::String,
            required: true,
            description: 'ID of the spend profile.'

          extension ::Gitlab::Graphql::Limit::FieldCallCount, limit: 1
        end
        # rubocop:enable GraphQL/ExtractType

        def spend_profiles
          check_spend_profiles_feature_flag!

          object.spend_profiles
        end

        def spend_profile(id:, lookahead:)
          check_spend_profiles_feature_flag!

          object.spend_profile(id, members: members_arguments(lookahead))
        end

        private

        # @note Only a single `members` selection is fetched with the spend profile. With aliases for several,
        #   the `members` call limit rejects all but the first.
        def members_arguments(lookahead)
          selections = lookahead.selections.select { |selection| selection.name == :members }
          return unless selections.one?

          # `Lookahead#arguments` returns `{}` for arguments that fail validation, which would fetch an unfiltered page.
          arguments = context.query.arguments_for(selections.first.ast_nodes.first, selections.first.field)
          arguments.keyword_arguments if arguments.respond_to?(:keyword_arguments)
        end

        def check_spend_profiles_feature_flag!
          return if ::Feature.enabled?(:spend_profiles_graphql_api, object.namespace)

          raise_resource_not_available_error!('spend_profiles_graphql_api feature flag is disabled')
        end
      end
    end
  end
end
