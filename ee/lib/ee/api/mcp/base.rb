# frozen_string_literal: true

module EE
  module API
    module Mcp
      module Base
        extend ActiveSupport::Concern

        prepended do
          helpers ::API::Orbit::QueryResponseHelpers

          helpers do
            extend ::Gitlab::Utils::Override
            include ::Gitlab::Utils::StrongMemoize

            override :mcp_denial_reason
            def mcp_denial_reason
              # On SaaS the instance setting does not gate access; the namespace-level
              # check is the authority.
              if ::Gitlab::Saas.feature_available?(:mcp_server_saas_only)
                authorizer = ::Ai::UserAuthorizer.for(current_user)
                return :no_enabled_namespace unless authorizer.any_group_with_mcp_server_enabled?

                nil
              else
                super
              end
            end
            strong_memoize_attr :mcp_denial_reason

            override :mcp_denial_message
            def mcp_denial_message
              return 'MCP server not enabled for any of your groups' if mcp_denial_reason == :no_enabled_namespace

              super
            end

            override :render_mcp_result
            def render_mcp_result(result)
              return super unless result.is_a?(::Analytics::Orbit::CommandInterceptor::OrbitQuery)

              render_orbit_response!(result.response)
            end

            override :mcp_request_container
            def mcp_request_container
              namespace_id = headers['X-Gitlab-Namespace-Id'].presence
              return unless namespace_id && ::Ai::ToolRules::McpGovernance.enabled_anywhere?

              namespace = find_namespace(namespace_id, allow_project_namespaces: true)
              container = namespace.is_a?(::Namespaces::ProjectNamespace) ? namespace.project : namespace
              return container if readable_container?(container)

              logger.warn(message: 'MCP namespace not found or inaccessible, using the default namespace',
                namespace_id: namespace_id)
              nil
            end

            def readable_container?(container)
              case container
              when ::Project then can?(current_user, read_project_ability, container)
              when ::Group then can?(current_user, :read_group, container)
              else false
              end
            end
          end
        end
      end
    end
  end
end
