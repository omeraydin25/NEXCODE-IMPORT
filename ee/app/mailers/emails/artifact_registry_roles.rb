# frozen_string_literal: true

module Emails # rubocop:disable Gitlab/BoundedContexts -- Existing module
  module ArtifactRegistryRoles
    extend ActiveSupport::Concern

    included do
      helper_method :artifact_registry_role_name
    end

    # @param organization_id [Integer]
    # @param user_id [Integer]
    # @param grants [Array<Hash>] each with 'resource_id', 'resource_type' ('namespace' or 'repository') and 'role'
    # @note The grant path holds only repository UUIDs, so the email counts repositories instead of naming them.
    def artifact_registry_roles_granted_email(organization_id, user_id, grants)
      @organization = ::Organizations::Organization.find_by_id(organization_id)
      @user = ::User.find_by_id(user_id)
      return unless @organization && @user
      return unless ::NotificationRecipients::BuildService.notifiable?(@user, :mention)

      @namespace_role = grants.find { |grant| grant['resource_type'] == 'namespace' }&.fetch('role')
      repository_grants = grants.select { |grant| grant['resource_type'] == 'repository' }
      @repository_count = repository_grants.size
      @repository_role = repository_grants.first['role'] if @repository_count == 1
      @repositories_url = artifact_registry_repositories_target_url if @repository_count > 1
      # Same gate as the Organization Access page, so the email links to it only when the user can open it.
      @access_url = artifact_registry_access_organization_url(@organization) if @namespace_role &&
        ::ArtifactRegistry::AccessManagerCheckService
          .can_view_organization_access?(current_user: @user, organization: @organization)

      # The subject is built before mail_with_locale switches locale, so build it in the recipient's.
      ::Gitlab::I18n.with_user_locale(@user) do
        email_with_layout(
          to: @user.notification_email_or_default,
          subject: subject(artifact_registry_roles_granted_subject)
        )
      end
    end

    private

    # @param role_key [String, Symbol]
    # @return [String, nil]
    # @note Called from the views so the name renders in the recipient's locale.
    def artifact_registry_role_name(role_key)
      case role_key.to_s
      when 'artifact_viewer' then s_('ArtifactRegistry|Artifact Viewer')
      when 'artifact_contributor' then s_('ArtifactRegistry|Artifact Contributor')
      when 'artifact_manager' then s_('ArtifactRegistry|Artifact Manager')
      when 'artifact_admin' then s_('ArtifactRegistry|Artifact Admin')
      end
    end

    # @return [String]
    def artifact_registry_roles_granted_subject
      return s_('ArtifactRegistry|Access to Artifact Central was granted') if @namespace_role
      return s_('ArtifactRegistry|Access to a repository in Artifact Central was granted') if @repository_count == 1

      format(
        ns_(
          'ArtifactRegistry|Access to %{count} repository in Artifact Central was granted',
          'ArtifactRegistry|Access to %{count} repositories in Artifact Central was granted',
          @repository_count
        ),
        count: @repository_count
      )
    end

    # @return [String]
    def artifact_registry_repositories_target_url
      slug = @organization.artifact_registry_resolved_slug
      return artifact_registry_repositories_organization_url(@organization, slug) if slug

      artifact_registry_organization_index_url(@organization)
    end
  end
end
