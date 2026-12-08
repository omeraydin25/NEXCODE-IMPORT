# frozen_string_literal: true

module API
  module Entities
    class AiSettings < Grape::Entity
      DEVELOPER_AND_ABOVE = ::Gitlab::Access.sym_options_with_admin
        .select { |_, level| level >= ::Gitlab::Access::DEVELOPER }.keys.map(&:to_s).freeze

      expose :duo_agent_platform_enabled,
        documentation: {
          type: 'Boolean', example: true,
          desc: 'If `true`, GitLab Duo Agent Platform features are enabled for the group.'
        }
      expose :duo_workflow_mcp_enabled,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, MCP support for GitLab Duo Agent Platform is enabled.'
        }
      expose :foundational_agents_default_enabled,
        documentation: {
          type: 'Boolean', example: true,
          desc: 'If `true`, new foundational agents are enabled by default for the group.'
        }
      expose :ai_catalog_restricted_to_group_hierarchy,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, the AI Catalog is restricted to items in the top-level group hierarchy.'
        }
      expose :ai_usage_data_collection_enabled,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, AI usage data collection is enabled for the group.'
        }
      expose :prompt_injection_protection_level,
        documentation: {
          type: 'String', example: 'no_checks',
          values: ::Ai::NamespaceSetting.prompt_injection_protection_levels.keys,
          desc: 'Prompt injection protection level.'
        }
      expose :web_search_enabled,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, web search is enabled in GitLab Duo Chat for the group.'
        }
      expose :duo_workflow_file_attachments_enabled,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, file attachments are allowed in GitLab Duo Chat for the group. Returned only for ' \
            'top-level groups on GitLab.com.'
        },
        if: ->(settings, _) {
          ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions) && settings.namespace.root?
        }
      expose :external_agent_audit_event_content_enabled,
        documentation: {
          type: 'Boolean', example: true,
          desc: 'If `true`, AI audit events from external agent sessions that `glab` uploads keep content ' \
            'such as prompts and tool arguments. If `false`, they keep metadata only. Returned for top-level ' \
            'groups only, and applies to all their subgroups and projects.'
        },
        if: ->(settings, _) { settings.namespace.root? }
      expose :include_recommended_allowed,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, recommended domains are included in the network access allowlist for GitLab ' \
            'Duo Agent Platform.'
        }
      expose :allow_all_unix_sockets,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, all Unix sockets are allowed for GitLab Duo Agent Platform.'
        }
      expose :allow_project_extension,
        documentation: {
          type: 'Boolean', example: true,
          desc: 'If `true`, projects can extend the network access domain allowlist for GitLab Duo Agent ' \
            'Platform.'
        }
      expose :require_sandbox,
        documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, flows that run on GitLab Runner fail when the execution environment sandbox ' \
            'is unavailable, instead of running without it. Applies only to top-level groups on ' \
            'GitLab.com.'
        }

      with_options if: ->(_, _) { customizable_permissions_enabled? } do
        expose :minimum_access_level_execute,
          documentation: {
            type: 'String', example: 'developer',
            values: ::Gitlab::Access.sym_options_with_admin.keys.map(&:to_s),
            desc: 'Minimum access level required to use GitLab Duo Agent Platform features. Behind a ' \
              'feature flag named `dap_group_customizable_permissions`, disabled by default.'
          } do |object|
          ::Gitlab::Access.sym_options_with_admin.key(object.minimum_access_level_execute)&.to_s
        end
        expose :minimum_access_level_execute_async,
          documentation: {
            type: 'String', example: 'developer',
            values: DEVELOPER_AND_ABOVE,
            desc: 'Minimum access level required to run GitLab Duo Agent Platform features in CI/CD. ' \
              'Behind a feature flag named `dap_group_customizable_permissions`, disabled by default.'
          } do |object|
          ::Gitlab::Access.sym_options_with_admin.key(object.minimum_access_level_execute_async)&.to_s
        end
        expose :minimum_access_level_manage,
          documentation: {
            type: 'String', example: 'maintainer',
            values: DEVELOPER_AND_ABOVE,
            desc: 'Minimum access level required to manage GitLab Duo Agent Platform. Behind a feature ' \
              'flag named `dap_group_customizable_permissions`, disabled by default.'
          } do |object|
          ::Gitlab::Access.sym_options_with_admin.key(object.minimum_access_level_manage)&.to_s
        end
        expose :minimum_access_level_enable_on_projects,
          documentation: {
            type: 'String', example: 'maintainer',
            values: DEVELOPER_AND_ABOVE,
            desc: 'Minimum access level required to enable GitLab Duo Agent Platform on projects. Behind a ' \
              'feature flag named `dap_group_customizable_permissions`, disabled by default.'
          } do |object|
          ::Gitlab::Access.sym_options_with_admin.key(object.minimum_access_level_enable_on_projects)&.to_s
        end
      end

      private

      def customizable_permissions_enabled?
        ::Feature.enabled?(:dap_group_customizable_permissions, object.namespace&.root_ancestor)
      end
    end
  end
end
