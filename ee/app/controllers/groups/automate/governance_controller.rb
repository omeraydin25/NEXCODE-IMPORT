# frozen_string_literal: true

module Groups
  module Automate
    class GovernanceController < Groups::ApplicationController
      feature_category :compliance_management

      before_action :authorize_read_governance!
      before_action do
        push_frontend_feature_flag(:ai_governance_dashboard, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_mcp_server_activity, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_tool_calls, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_connected_agents_filter, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_dashboard_charts, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_skillguard_widget, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_dashboard_side_panels, @group, type: :wip)
        push_frontend_feature_flag(:ai_governance_audit_events_filters, @group, type: :wip)
        push_frontend_feature_flag(:ai_governance_tool_risk_filter, @group, type: :wip)
        push_frontend_feature_flag(:ai_governance_violations, @group.root_ancestor, type: :wip)
        push_frontend_feature_flag(:ai_governance_sessions_api, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_connected_agents, @group, type: :wip)
        push_frontend_feature_flag(:ai_governance_session_usage, @group, type: :beta)
        push_frontend_feature_flag(:ai_governance_dashboard_ga_layout, @group, type: :wip)
        push_frontend_feature_flag(:ai_governance_revoke_user_access_ui, @group, type: :wip)
        push_frontend_feature_flag(:duo_tool_governance_messaging_surface, @group.root_ancestor, type: :wip)
      end

      def index
        @governance_permitted_tabs = page_availability.permitted_tabs
        @ai_audit_events_storage_enabled = group.ai_audit_events_storage_enabled
        @can_revoke_user_access = Feature.enabled?(:ai_governance_revoke_user_access_ui, group, type: :wip) &&
          can?(current_user, :update_enterprise_user, group)
        @ai_governance_enabled = !::Ai::Governance::AgentGovernance.gated_off?(group)
        @ai_governance_settings_path = ai_governance_settings_path
        @skillguard_status = skillguard_status
      end

      private

      # @note Settings > Secure holds ai_governance_enabled only while ai_governance_settings_page is on.
      def ai_governance_settings_path
        if ::Ai::Governance::AgentGovernance.session_gate_enabled?(group) && group.ai_governance_setting_available?
          group_settings_secure_path(group)
        else
          group_settings_gitlab_duo_configuration_index_path(group)
        end
      end

      def skillguard_status
        return unless Feature.enabled?(:ai_governance_skillguard_widget, group, type: :beta)
        return unless @governance_permitted_tabs.include?(::Ai::Governance::PageAvailability::DASHBOARD)

        ::Ai::Governance::SkillguardStatus.new(group, current_user).to_h
      end

      def authorize_read_governance!
        render_404 unless page_availability.available?
      end

      def page_availability
        @page_availability ||= ::Ai::Governance::PageAvailability
          .new(group, current_user, organization: ::Current.organization)
      end
    end
  end
end
