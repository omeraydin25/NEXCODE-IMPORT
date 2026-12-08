# frozen_string_literal: true

module Organizations
  module ArtifactRegistryHelper
    # @param organization [Organizations::Organization]
    # @param slug [String] the slug the SPA router anchors on
    # @param registry_status [String, nil] the status Artifact Registry returned, nil when unreachable
    # @return [String] the app data as JSON
    def artifact_registry_repositories_app_data(organization, slug, registry_status:)
      {
        organization_gid: organization.to_global_id,
        slug: slug,
        base_path: artifact_registry_repositories_organization_path(organization, slug),
        client_base_url: artifact_registry_client_base_url,
        organization_access_path: readable_organization_access_path(organization),
        registry_status: registry_status,
        # Only GitLab.com subscriptions have usage limits, so only there does the
        # read-only alert name them beside the overage terms.
        gitlab_com_subscriptions: ::GitlabSubscriptions::SubscriptionHelper.gitlab_com_subscription?,
        support_url: ::Gitlab::Saas.customer_support_url
      }.to_json
    end

    def artifact_registry_setup_app_data(organization)
      {
        organization_path: organization.path,
        client_base_url: artifact_registry_client_base_url
      }.to_json
    end

    private

    # Nil unless ArtifactRegistry::Configuration.configured?, which is the same predicate the
    # Artifact Registry routes gate on, so a view that renders always carries an origin rather
    # than composing a package-manager URL from a value the gate refused.
    def artifact_registry_client_base_url
      ::ArtifactRegistry::Configuration.client_base_url
    end

    def readable_organization_access_path(organization)
      return unless ::ArtifactRegistry::AccessManagerCheckService
        .can_view_organization_access?(current_user: current_user, organization: organization)

      artifact_registry_access_organization_path(organization)
    end
  end
end
