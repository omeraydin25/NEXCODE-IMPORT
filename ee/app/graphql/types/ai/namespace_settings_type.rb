# frozen_string_literal: true

module Types
  module Ai
    class NamespaceSettingsType < BaseObject
      graphql_name 'AiNamespaceSettings'

      authorize :read_namespace

      def self.authorization_scopes
        [:api, :read_api, :ai_workflows]
      end

      field :duo_workflow_mcp_enabled,
        GraphQL::Types::Boolean,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Indicates whether the namespace has MCP enabled.'

      field :prompt_injection_protection_level,
        ::Types::Ai::PromptInjectionProtectionLevelEnum,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Level of prompt injection protection for the namespace.'

      field :web_search_enabled,
        GraphQL::Types::Boolean,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Indicates whether web search is allowed in GitLab Duo Chat for the namespace.'

      field :ai_catalog_restricted_to_group_hierarchy,
        GraphQL::Types::Boolean,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: "Indicates whether the AI Catalog is restricted to items within the top-level group's hierarchy."

      field :external_agent_audit_event_content_enabled,
        GraphQL::Types::Boolean,
        null: false,
        scopes: [:api, :read_api, :ai_workflows],
        description: 'Indicates whether AI audit events from external agent sessions that glab uploads ' \
          'keep content. When false, they keep metadata only. Set on the top-level group, which ' \
          'applies it to all its subgroups and projects.'

      def external_agent_audit_event_content_enabled
        object.namespace.root_ancestor.external_agent_audit_event_content_enabled
      end
    end
  end
end
