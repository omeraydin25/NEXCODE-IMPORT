# frozen_string_literal: true

module Projects
  module Security
    class SastConfigurationController < Projects::ApplicationController
      include SecurityAndCompliancePermissions
      include SecurityDashboardsPermissions

      alias_method :vulnerable, :project

      before_action :authorize_read_security_configuration!

      feature_category :static_application_security_testing
      urgency :low

      def show; end

      private

      def authorize_read_security_configuration!
        render_403 unless can?(current_user, :read_security_configuration, project)
      end
    end
  end
end
