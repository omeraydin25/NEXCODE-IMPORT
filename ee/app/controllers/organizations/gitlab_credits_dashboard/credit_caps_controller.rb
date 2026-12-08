# frozen_string_literal: true

module Organizations
  module GitlabCreditsDashboard
    class CreditCapsController < ::Organizations::ApplicationController
      feature_category :consumables_cost_management

      before_action :authorize_update_subscription_usage_cap!
      before_action do
        push_frontend_feature_flag(:credit_caps_bulk_update, organization.billing_namespace)
        push_frontend_feature_flag(:credit_caps_daily_cap, organization.billing_namespace)
      end

      def show; end

      private

      # @note The policy also requires organization_billing and an entitled billing namespace.
      def authorize_update_subscription_usage_cap!
        render_404 unless can?(current_user, :update_subscription_usage_cap, organization)
      end
    end
  end
end
