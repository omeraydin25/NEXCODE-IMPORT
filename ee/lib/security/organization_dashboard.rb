# frozen_string_literal: true

module Security
  # Whether the Organization security dashboard is available for an Organization. The menu, the page and the
  # GraphQL resolver all ask this, so they cannot disagree.
  module OrganizationDashboard
    # @note A linked group's projects stay in the default organization, so the dashboard would not include them.
    # @todo Remove the linked check with linked organizations: https://gitlab.com/gitlab-org/gitlab/-/work_items/645290
    def self.available?(organization)
      ::Feature.enabled?(:organization_security_dashboard, organization) &&
        !::Organizations::LinkedGroup.linked?(organization)
    end
  end
end
