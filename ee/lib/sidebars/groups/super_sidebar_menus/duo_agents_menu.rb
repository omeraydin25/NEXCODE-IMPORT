# frozen_string_literal: true

module Sidebars # rubocop:disable Gitlab/BoundedContexts -- Existing module
  module Groups
    module SuperSidebarMenus
      class DuoAgentsMenu < ::Sidebars::Menu
        AI_CATALOG_ITEM_ROUTES = %w[agents foundational_agents flows skills].freeze

        override :configure_menu_items
        def configure_menu_items
          return false unless current_user

          duo_features_enabled = context.group.duo_features_enabled
          show_integrations = show_integrations_menu_item?
          show_governance = show_governance_menu_item?

          return false unless duo_features_enabled || show_integrations || show_governance

          add_duo_catalog_menu_items if duo_features_enabled
          # Integrations does not depend on Duo features, only on its own ability.
          add_item(integrations_menu_item) if show_integrations
          add_item(governance_menu_item) if show_governance

          true
        end

        override :title
        def title
          s_('DuoAgentsPlatform|AI')
        end

        override :sprite_icon
        def sprite_icon
          'tanuki-ai'
        end

        override :active_routes
        def active_routes
          { controller: :duo_agents_platform }
        end

        private

        def add_duo_catalog_menu_items
          if ai_catalog_unified_views_enabled?
            add_item(ai_catalog_menu_item)
          else
            add_item(ai_catalog_agents_menu_item)
            add_item(ai_catalog_flows_menu_item) if show_flows_menu_item?
          end

          add_item(ai_catalog_mcp_servers_menu_item) if show_mcp_servers_menu_item?
        end

        def ai_catalog_unified_views_enabled?
          ::Feature.enabled?(:ai_catalog_unified_views, context.current_user)
        end

        def show_mcp_servers_menu_item?
          Ability.allowed?(context.current_user, :read_ai_catalog_mcp_server, context.group)
        end

        def show_flows_menu_item?
          Ability.allowed?(context.current_user, :read_ai_catalog_flow, context.group) ||
            Ability.allowed?(context.current_user, :read_ai_foundational_flow, context.group)
        end

        def show_governance_menu_item?
          # With the gate on, the page is reachable without GitLab Duo, to show the empty state.
          (context.group.duo_features_enabled ||
            ::Ai::Governance::AgentGovernance.session_gate_enabled?(context.group)) &&
            ::Ai::Governance::PageAvailability.new(context.group, context.current_user).available?
        end

        # @note The permission also covers the claude_code_compliance_api_ingestion feature flag and top-level groups.
        def show_integrations_menu_item?
          Ability.allowed?(context.current_user, :read_anthropic_compliance_integration, context.group)
        end

        def ai_catalog_menu_item
          link = group_automate_path(context.group)

          ::Sidebars::MenuItem.new(
            title: s_('AICatalog|AI Catalog'),
            link: link,
            # Matches the root: every other AI page also lives under it.
            active_routes: {
              page: link,
              path_starts_with: AI_CATALOG_ITEM_ROUTES.map { |route| "#{link}/#{route}" }
            },
            item_id: :ai_catalog,
            library_icon: 'tanuki-ai',
            description: s_('AICatalog|Manage AI Catalog items'),
            tier: :add_on
          )
        end

        def ai_catalog_agents_menu_item
          link = group_automate_agents_path(context.group)

          ::Sidebars::MenuItem.new(
            title: s_('AICatalog|Agents'),
            link: link,
            active_routes: { path_starts_with: link },
            item_id: :ai_agents,
            library_icon: 'agent-ai',
            description: _('Manage AI agents and flows'),
            tier: :add_on
          )
        end

        def ai_catalog_flows_menu_item
          link = group_automate_flows_path(context.group)

          ::Sidebars::MenuItem.new(
            title: s_('AICatalog|Flows'),
            link: link,
            active_routes: { path_starts_with: link },
            item_id: :ai_flows,
            library_icon: 'flow-ai',
            description: _('Manage AI flows'),
            tier: :add_on
          )
        end

        def ai_catalog_mcp_servers_menu_item
          link = group_automate_mcp_servers_path(context.group)

          ::Sidebars::MenuItem.new(
            title: s_('AICatalog|MCP servers'),
            link: link,
            active_routes: { path_starts_with: link },
            item_id: :ai_catalog_mcp_servers,
            library_icon: 'mcp',
            description: s_('AICatalog|Connect MCP servers to extend agent tooling'),
            tier: :add_on
          )
        end

        def governance_menu_item
          ::Sidebars::MenuItem.new(
            title: _('Governance'),
            link: group_automate_governance_path(context.group),
            active_routes: { path: 'groups/automate/governance#index' },
            item_id: :governance,
            library_icon: 'tanuki-ai',
            description: s_('AiGovernance|Monitor and control AI agents in your group'),
            tier: :add_on
          )
        end

        def integrations_menu_item
          ::Sidebars::MenuItem.new(
            title: s_('AiGovernance|Integrations'),
            link: group_automate_integrations_path(context.group),
            active_routes: {
              path: %w[groups/automate/integrations#index groups/automate/integrations#anthropic_compliance]
            },
            item_id: :ai_integrations,
            library_icon: 'tanuki-ai',
            description: s_('AiGovernance|Bring AI platform activity into AI Governance'),
            tier: :add_on
          )
        end
      end
    end
  end
end
