# frozen_string_literal: true

module Types
  module Ai
    class BulkToolRuleInputType < BaseInputObject
      graphql_name 'BulkToolRuleInput'
      description 'Input for a single tool rule update within a bulk operation.'

      argument :tool_id, GraphQL::Types::String,
        required: true,
        description: 'Tool name string identifying the tool to update. For example, "create_issue".'

      argument :web_access, Types::Ai::ToolPermissionEnum,
        required: false,
        description: 'Permission mode for web surface. ' \
          'Omitting the field sets it to null, clearing any existing value.'

      argument :local_access, Types::Ai::ToolPermissionEnum,
        required: false,
        description: 'Permission mode for local or IDE surface. ' \
          'Omitting the field sets it to null, clearing any existing value.'

      argument :background_access, Types::Ai::BackgroundToolPermissionEnum,
        required: false,
        experiment: { milestone: '19.3' },
        description: 'Permission mode for the background-flow surface. ' \
          'Omitting the field sets it to null, clearing any existing value.'

      argument :external_surface_access, Types::Ai::ToolPermissionEnum,
        required: false,
        as: :messaging_access,
        experiment: { milestone: '19.7' },
        description: 'Permission mode for External surfaces for GitLab Duo, such as GitLab Duo in Slack. ' \
          'Omitting the field sets it to null, clearing any existing value. ' \
          'When the `duo_tool_governance_messaging_surface` feature flag is disabled, ' \
          'the value must match the stored value.'
    end
  end
end
