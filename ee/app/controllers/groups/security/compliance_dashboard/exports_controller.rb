# frozen_string_literal: true

module Groups
  module Security
    module ComplianceDashboard
      class ExportsController < Groups::ApplicationController
        include Groups::SecurityFeaturesHelper

        before_action :authorize_compliance_dashboard!
        before_action :authorize_compliance_status_report!, only: :compliance_status_report
        before_action :authorize_violations_report!, only: :violations_report

        feature_category :compliance_management

        def compliance_status_report
          ComplianceManagement::ComplianceFramework::ProjectRequirementStatuses::ExportService
            .new(user: current_user, group: group).email_export

          flash[:notice] = _('After the report is generated, an email will be sent with the report attached.')

          redirect_to group_security_compliance_dashboard_path(group)
        end

        def violations_report
          ComplianceManagement::Groups::ComplianceViolations::ExportService
            .new(user: current_user, group: group).email_export

          flash[:notice] = _('After the report is generated, an email will be sent with the report attached.')

          redirect_to group_security_compliance_dashboard_path(group)
        end

        private

        def authorize_compliance_status_report!
          render_404 unless can?(current_user, :read_compliance_adherence_report, group)
        end

        def authorize_violations_report!
          render_404 unless can?(current_user, :read_compliance_violations_report, group)
        end
      end
    end
  end
end
