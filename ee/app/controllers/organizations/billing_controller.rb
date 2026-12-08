# frozen_string_literal: true

module Organizations
  class BillingController < ::Organizations::ApplicationController
    feature_category :subscription_management
    urgency :low

    before_action :check_interim_org_billing_ui_enabled!
    before_action :authorize_edit_billing!
    before_action :check_not_trialling!

    def show
      @plans_data = fetch_plans_data
    end

    private

    def check_interim_org_billing_ui_enabled!
      render_404 unless ::Feature.enabled?(:interim_org_billing_ui, organization)
    end

    def authorize_edit_billing!
      render_404 unless can?(current_user, :edit_billing, organization)
    end

    def check_not_trialling!
      render_404 if ::GitlabSubscriptions::OrganizationBilling.trialling?(organization)
    end

    def fetch_plans_data
      namespace = organization.billing_namespace
      return if namespace.nil? || ::GitlabSubscriptions::OrganizationBilling.top_tier?(organization)

      ::GitlabSubscriptions::FetchSubscriptionPlansService
        .new(plan: namespace.plan_name_for_upgrading, namespace_id: namespace.id)
        .execute
    end
  end
end
