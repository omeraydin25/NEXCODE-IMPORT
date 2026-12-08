# frozen_string_literal: true

module Groups
  module Automate
    class IntegrationsController < Groups::ApplicationController
      feature_category :ai_governance

      before_action :authorize_read_integrations!
      before_action :authorize_update_integration!, only: :anthropic_compliance

      def index
        @audit_events_path = audit_log_tab_path
      end

      def anthropic_compliance; end

      private

      # @note The policy covers the claude_code_compliance_api_ingestion feature flag and top-level groups.
      def authorize_read_integrations!
        render_404 unless can?(current_user, :read_anthropic_compliance_integration, group)
      end

      def authorize_update_integration!
        render_404 unless can?(current_user, :update_anthropic_compliance_integration, group)
      end

      # @note The audit log tab needs read_agent_artifacts, which the integration abilities do not cover.
      def audit_log_tab_path
        tab = ::Ai::Governance::PageAvailability::AGENT_ARTIFACTS
        return '' unless ::Ai::Governance::PageAvailability.new(group, current_user).permitted_tabs.include?(tab)

        group_automate_governance_path(group, tab: tab)
      end
    end
  end
end
