# frozen_string_literal: true

module Types
  module Govern
    # rubocop:disable Graphql/AuthorizeTypes -- Static catalog container; the parent organization, group, or project field gates visibility.
    class PolicyStoreType < BaseObject
      graphql_name 'PolicyStore'
      description 'Catalogs available when creating a policy in the policy store.'

      authorize_granular_token skip_reason: :parent_authorizes

      field :actions, [::Types::Govern::PolicyStoreActionType],
        null: false,
        experiment: { milestone: '19.4' },
        description: 'Actions available when creating a policy in the policy store.'

      field :policies, ::Types::Govern::PolicyType.connection_type,
        null: true,
        authorize: :read_govern_policy,
        resolver: ::Resolvers::Govern::PoliciesResolver,
        connection_extension: Gitlab::Graphql::Extensions::ForwardOnlyExternallyPaginatedArrayExtension,
        max_page_size: ::Gitlab::PolicyStore::Ports::PolicyRepository::MAX_PER_PAGE,
        experiment: { milestone: '19.4' },
        description: 'Policies stored in the policy store for the organization, group, or project. ' \
          "For a group, organization-wide, ancestor, and descendant groups' policies are included. " \
          "For a project, organization-wide policies and its ancestor groups' policies are included. " \
          'Policies are not filtered by their scope. ' \
          'Only `first` and `after` are supported; page with `pageInfo.endCursor`. ' \
          "Only the first #{::Gitlab::PolicyStore::Ports::PolicyRepository::MAX_OFFSET} policies can be paged. " \
          'The `ids` argument cannot be combined with pagination arguments. ' \
          'Returns `null` when the current user cannot read the policies of the container.'

      field :policy_evaluations, ::Types::Govern::PolicyEvaluationType.connection_type,
        null: true,
        authorize: :read_govern_policy,
        resolver: ::Resolvers::Govern::PolicyEvaluationsResolver,
        connection_extension: Gitlab::Graphql::Extensions::ForwardOnlyExternallyPaginatedArrayExtension,
        experiment: { milestone: '19.4' },
        description: 'Evaluations of the policies stored in the policy store. ' \
          'Always `null`: evaluations are not returned yet. ' \
          'Only `first` and `after` are supported.'

      field :rules, [::Types::Govern::PolicyStoreRuleType],
        null: false,
        experiment: { milestone: '19.4' },
        description: 'Rule kinds available when creating a policy in the policy store.'

      # One check reads up to Impact::Analysis::MAX_PROJECTS projects, so a
      # query may ask for it once.
      field :impact, ::Types::Govern::PolicyImpactType,
        null: true,
        authorize: :read_govern_policy,
        resolver: ::Resolvers::Govern::ImpactResolver,
        experiment: { milestone: '19.7' },
        description: 'Impact of a policy before it is saved: the projects in its scope ' \
          'that violate its rules today. Available for an organization or a group. ' \
          'A project returns an error. ' \
          'Returns `null` when the current user cannot read the policies of the container. ' \
          'This field can be requested only once in any single query.' do
        extension(::Gitlab::Graphql::Limit::FieldCallCount, limit: 1)
      end

      field :tool_call_presets, [::Types::Govern::PolicyStoreToolCallPresetType],
        null: false,
        experiment: { milestone: '19.7' },
        description: 'Built-in AI tool call rules available when creating a policy ' \
          'on the `ai_agent.before_tool_call` trigger.'

      field :triggers, [::Types::Govern::PolicyStoreTriggerType],
        null: false,
        experiment: { milestone: '19.4' },
        description: 'Triggers available when creating a policy in the policy store. ' \
          'Omits `ai_agent.before_tool_call` unless the `ai_agent_tool_call_policies` feature flag ' \
          'is enabled for the root group, or fully enabled for an organization.'

      def actions
        ::Gitlab::PolicyStore::Actions::ALL
      end

      def rules
        ::Gitlab::PolicyStore::Rules::ALL
      end

      def tool_call_presets
        ::Gitlab::PolicyStore::ToolCallCatalog.all
      end

      def triggers
        ::Govern::PolicyStore::AuthorableTriggers.for(object)
      end
    end
    # rubocop:enable Graphql/AuthorizeTypes
  end
end
