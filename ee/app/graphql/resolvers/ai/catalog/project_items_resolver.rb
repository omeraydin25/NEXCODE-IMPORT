# frozen_string_literal: true

module Resolvers
  module Ai
    module Catalog
      class ProjectItemsResolver < BaseResolver
        include ::Ai::Catalog::ItemPolicyPreloading

        description 'AI Catalog items for a project.'

        type ::Types::Ai::Catalog::ItemInterface.connection_type, null: false

        argument :item_types, [::Types::Ai::Catalog::ItemTypeEnum],
          required: false,
          description: 'Types of items to retrieve.'

        argument :enabled,
          GraphQL::Types::Boolean,
          required: false,
          description: 'Include only items that are enabled or disabled in the project.',
          deprecated: { reason: 'Use `enabledBy`', milestone: '19.7' }

        argument :enabled_by, [::Types::Ai::Catalog::ProjectItemEnabledByEnum],
          required: false,
          validates: { length: { maximum: ::Types::BaseArgument::MAX_ARRAY_SIZE } },
          description: 'Return only items enabled in any of these ways, ' \
            'or not enabled at all when `NONE` is included. ' \
            'No filtering is applied when omitted or empty. ' \
            "Maximum is #{::Types::BaseArgument::MAX_ARRAY_SIZE} items."

        argument :all_available,
          GraphQL::Types::Boolean,
          required: false,
          description: 'Include public items from the AI Catalog.',
          deprecated: { reason: 'Use `managed`', milestone: '19.7' }

        argument :managed,
          GraphQL::Types::Boolean,
          required: false,
          description: 'When `true`, return only items managed by the project. ' \
            'Otherwise, also include items from the AI Catalog that the project can enable.'

        argument :search, GraphQL::Types::String,
          required: false,
          description: 'Search items by name and description.'

        argument :sort, ::Types::Ai::Catalog::ItemsSortEnum,
          required: false,
          description: 'Sort order of items.'

        validates mutually_exclusive: [:enabled, :enabled_by]
        validates mutually_exclusive: [:all_available, :managed]

        def resolve(enabled: nil, all_available: nil, **args)
          # Deprecated arguments, kept until the frontend stops sending them, which
          # https://gitlab.com/gitlab-org/gitlab/-/merge_requests/261644 does. `enabled: false` returned
          # items not enabled directly in the project, so items inherited from the group still match.
          args[:enabled_by] = enabled ? %w[direct] : %w[none group_inheritance] unless enabled.nil?
          args[:managed] = !all_available unless all_available.nil?

          ::Ai::Catalog::ProjectItemsFinder.new(
            current_user,
            object,
            params: args
          ).execute
        end
      end
    end
  end
end
