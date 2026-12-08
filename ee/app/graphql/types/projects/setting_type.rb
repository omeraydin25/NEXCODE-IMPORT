# frozen_string_literal: true

module Types
  module Projects
    # rubocop: disable Graphql/AuthorizeTypes -- parent handles auth
    class SettingType < BaseObject
      graphql_name 'ProjectSetting'

      authorize_granular_token parent_authorizes: :read_project

      field :duo_features_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether GitLab Duo features are enabled for the project.'

      field :tool_approval_for_session_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether tool approval for Duo Workflow sessions is enabled for the project.'

      field :duo_auto_mode_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether Duo Agent Platform auto mode is enabled for the project.'

      field :duo_context_exclusion_settings, # rubocop:disable GraphQL/ExtractType -- can't move existing field
        Types::Projects::DuoContextExclusionSettingsType,
        null: true,
        description: 'Settings for excluding files from Duo context.'

      field :project,
        Types::ProjectType,
        null: true,
        description: 'Project the settings belong to.'

      field :web_based_commit_signing_enabled,
        GraphQL::Types::Boolean,
        null: false,
        description: 'Indicates whether web-based commit signing is enabled for the project.',
        experiment: { milestone: '18.2' }

      field :ai_audit_events_storage_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether AI audit events are stored for the project.',
        experiment: { milestone: '19.2' }

      # rubocop:disable GraphQL/ExtractType -- flat fields match the ProjectSettingsUpdate arguments
      field :ai_governance_dap_dashboard_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether the AI Governance dashboard for GitLab Duo Agent Platform ' \
          'is turned on for the project.',
        experiment: { milestone: '19.7' }

      field :ai_governance_external_agents_dashboard_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether the AI Governance dashboard for external agents is turned on for the project.',
        experiment: { milestone: '19.7' }

      field :ai_governance_mcp_auditing_enabled,
        GraphQL::Types::Boolean,
        null: true,
        description: 'Indicates whether MCP auditing is turned on for the project.',
        experiment: { milestone: '19.7' }
      # rubocop:enable GraphQL/ExtractType
    end
    # rubocop: enable Graphql/AuthorizeTypes
  end
end
