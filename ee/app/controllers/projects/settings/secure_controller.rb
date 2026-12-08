# frozen_string_literal: true

module Projects
  module Settings
    class SecureController < Projects::ApplicationController
      layout 'project_settings'

      before_action :authorize_admin_project!
      before_action :check_ai_governance_availability!

      feature_category :ai_governance
      urgency :low

      def show; end

      def ai_governance
        result = ::Projects::UpdateService.new(project, current_user, project_setting_attributes: ai_governance_params)
          .execute

        if result[:status] == :success
          render json: {}, status: :ok
        else
          render json: { message: result[:message] }, status: :unprocessable_entity
        end
      end

      private

      def check_ai_governance_availability!
        render_404 unless ::Feature.enabled?(:ai_governance_settings_page, project.root_ancestor, type: :wip)
      end

      def ai_governance_params
        params.require(:project).permit(
          :ai_governance_enabled,
          :ai_audit_events_storage_enabled,
          *::Ai::Governance::SubSettings::SETTINGS
        )
      end
    end
  end
end
