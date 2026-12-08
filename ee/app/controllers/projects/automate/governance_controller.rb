# frozen_string_literal: true

module Projects
  module Automate
    class GovernanceController < Projects::ApplicationController
      feature_category :compliance_management

      before_action :authorize_read_governance!
      before_action do
        push_frontend_feature_flag(:ai_governance_dashboard, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_mcp_server_activity, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_tool_calls, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_connected_agents_filter, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_dashboard_charts, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_skillguard_widget, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_dashboard_side_panels, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_audit_events_filters, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_tool_risk_filter, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_violations, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_sessions_api, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_connected_agents, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_session_usage, project.root_ancestor, type: :beta)
        push_frontend_feature_flag(:ai_governance_dashboard_ga_layout, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_revoke_user_access_ui, project.root_ancestor, type: :wip)
        push_frontend_feature_flag(:duo_tool_governance_messaging_surface, project.root_ancestor, type: :wip)
      end

      def index
        @governance_permitted_tabs = page_availability.permitted_tabs
        @ai_tool_rules_editable =
          @governance_permitted_tabs.include?(::Ai::Governance::PageAvailability::TOOL_MANAGEMENT) &&
          can?(current_user, :update_ai_tool_rule, project.root_ancestor)
        @ai_audit_events_storage_enabled = project.ai_audit_events_storage_enabled
        @can_revoke_user_access =
          Feature.enabled?(:ai_governance_revoke_user_access_ui, project.root_ancestor, type: :wip) &&
          can?(current_user, :update_enterprise_user, project.root_ancestor)
        @ai_governance_enabled = !::Ai::Governance::AgentGovernance.gated_off?(project)
        @ai_governance_settings_path = ai_governance_settings_path
        @skillguard_status = skillguard_status
      end

      private

      # @note Settings > Secure holds ai_governance_enabled only while ai_governance_settings_page is on.
      def ai_governance_settings_path
        if ::Ai::Governance::AgentGovernance.session_gate_enabled?(project) &&
            ::Feature.enabled?(:ai_governance_settings_page, project.root_ancestor, type: :wip)
          project_settings_secure_path(project)
        else
          group_settings_gitlab_duo_configuration_index_path(project.root_ancestor)
        end
      end

      def skillguard_status
        return unless Feature.enabled?(:ai_governance_skillguard_widget, project.root_ancestor, type: :beta)
        return unless @governance_permitted_tabs.include?(::Ai::Governance::PageAvailability::DASHBOARD)

        ::Ai::Governance::SkillguardStatus.new(project, current_user).to_h
      end

      def authorize_read_governance!
        render_404 unless page_availability.available?
      end

      def page_availability
        @page_availability ||= ::Ai::Governance::PageAvailability
          .new(project, current_user, organization: ::Current.organization)
      end
    end
  end
end
