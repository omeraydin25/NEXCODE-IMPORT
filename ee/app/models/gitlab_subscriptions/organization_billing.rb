# frozen_string_literal: true

module GitlabSubscriptions
  module OrganizationBilling
    TRIAL_PLANS = (
      ::GitlabSubscriptions::SystemDefined::Plan::FREE_TRIAL_PLANS |
      ::GitlabSubscriptions::SystemDefined::Plan::ULTIMATE_TRIAL_PLANS
    ).freeze

    # Gates GitLab Credits usage and caps only, not organization billing as a whole
    # (see .nominated?). Policies check this, so keep it fail-closed.
    def self.credits_active?(organization)
      nominated?(organization) && organization.billing_namespace.gitlab_credits_entitled?
    end

    # The nominated group belongs to the Organization, whatever its plan. A Free
    # nominated group is how an Organization makes its first purchase.
    def self.nominated?(organization)
      return false unless ::Feature.enabled?(:organization_billing, organization)

      namespace = organization.billing_namespace
      !!namespace&.group_namespace? && namespace.organization_id == organization.id
    end

    # @note The Organization billing page is not available while the nominated group is on a trial.
    def self.trialling?(organization)
      TRIAL_PLANS.include?(organization.billing_namespace&.actual_plan_name)
    end

    def self.top_tier?(organization)
      ::GitlabSubscriptions::SystemDefined::Plan::TOP_PLANS.include?(organization.billing_namespace&.actual_plan_name)
    end

    # The nominated group when organization_billing is enabled, otherwise nil. Cached per request.
    def self.billing_namespace(organization)
      return if organization.default?

      ::Gitlab::SafeRequestStore.fetch(billing_namespace_store_key(organization.id)) do
        organization.billing_namespace if ::Feature.enabled?(:organization_billing, organization)
      end
    end

    def self.billing_namespace_store_key(organization_id)
      "organizations:#{organization_id}:billing_namespace"
    end
  end
end
