# frozen_string_literal: true

module GitlabSubscriptions
  # Owning a group doesn't grant access to Organization billing, so group Owners who
  # can't read the Organization credits page see a message instead of a 404.
  module OrganizationCreditsRedirect
    extend ActiveSupport::Concern

    private

    # @return [void]
    def redirect_organization_billed_group!
      return unless group.organization_billing_namespace

      organization = group.root_ancestor.organization

      if can?(current_user, :read_subscription_usage, organization)
        redirect_to organization_credits_destination(organization)
      else
        render 'shared/gitlab_credits/managed_by_organization'
      end

      nil
    end

    # @param organization [Organizations::Organization]
    # @return [String] the Organization page this group page redirects to
    # @note Override in controllers whose page has its own Organization equivalent. The destination
    #   controller applies its own access checks.
    def organization_credits_destination(organization)
      gitlab_credits_dashboard_organization_path(organization)
    end
  end
end
