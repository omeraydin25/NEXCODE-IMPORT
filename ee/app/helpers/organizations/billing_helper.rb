# frozen_string_literal: true

module Organizations
  module BillingHelper
    include ::BillingPlansHelper

    def organization_billing_data(organization, plans_data = nil)
      {
        organization_gid: organization.to_global_id.to_s,
        view_model: ::Gitlab::Json.generate(
          gitlab_subscription: gitlab_subscription_data(organization),
          upgrade_plans: upgrade_plans_data(organization, plans_data)
        )
      }
    end

    def show_organization_billing_sales_block?(organization)
      return false if organization.billing_namespace.nil?
      return false if organization.gitlab_subscription.paid_and_expired?

      !::GitlabSubscriptions::OrganizationBilling.top_tier?(organization)
    end

    private

    def gitlab_subscription_data(organization)
      subscription = organization.gitlab_subscription
      return unless subscription

      namespace = organization.billing_namespace
      plan = namespace.actual_plan

      {
        plan: { name: plan.name, title: plan.title },
        expired: subscription.paid_and_expired?,
        end_date: subscription.end_date,
        renew_url: plan_renew_url(namespace)
      }
    end

    def upgrade_plans_data(organization, plans_data)
      namespace = organization.billing_namespace
      premium_plan = find_plan(plans_data.to_a, ::GitlabSubscriptions::SystemDefined::Plan::PREMIUM)
      ultimate_plan = find_plan(plans_data.to_a, ::GitlabSubscriptions::SystemDefined::Plan::ULTIMATE)
      return unless namespace && premium_plan && ultimate_plan

      {
        upgrade_to_premium_url: plan_purchase_or_upgrade_url(namespace, premium_plan),
        upgrade_to_ultimate_url: plan_purchase_or_upgrade_url(namespace, ultimate_plan),
        upgrade_to_premium_tracking_url: upgrade_tracking_path(namespace, premium_plan),
        upgrade_to_ultimate_tracking_url: upgrade_tracking_path(namespace, ultimate_plan),
        eligible_for_trial: namespace.eligible_for_trial?,
        trial_active: namespace.trial_active?,
        start_trial_path: new_trial_path(namespace_id: namespace.id)
      }
    end

    def upgrade_tracking_path(namespace, plan)
      track_cart_abandonment_gitlab_subscriptions_hand_raise_leads_path(namespace_id: namespace.id, plan: plan.code)
    end
  end
end
