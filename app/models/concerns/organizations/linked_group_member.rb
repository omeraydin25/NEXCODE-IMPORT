# frozen_string_literal: true

module Organizations
  # Adds each new member of a linked top-level group, its subgroups or its projects to the Organization that
  # links the group, alongside the member's own Organization. Owners of the top-level group become owners of the
  # Organization. See Organizations::LinkedGroup.
  module LinkedGroupMember
    extend ActiveSupport::Concern

    private

    # @note Called from Member#create_organization_user_record, after the member joins their own Organization.
    def create_linked_organization_user_record
      organization_id = linked_organization_id
      return if organization_id.nil? || organization_id == source.organization_id

      organization = ::Organizations::Organization.find_by_id(organization_id)
      return unless organization && ::Organizations::LinkedGroup.enabled_for?(organization)

      if linked_group_owner?
        ::Organizations::OrganizationUser.create_organization_record_for(user_id, organization_id, access_level: :owner)
        grant_linked_organization_admin_role(organization_id)
      else
        ::Organizations::OrganizationUser.create_organization_record_for(user_id, organization_id)
      end
    end

    # @note A later promotion to owner of the top-level group makes the user an owner of the linking Organization.
    #   Demotion leaves the Organization owner in place, as the sync only adds.
    def promoted_to_owner?
      saved_change_to_access_level?(to: ::Gitlab::Access::OWNER)
    end

    # @note Bots and service accounts join as default users, so a token with the Owner role gains no Organization
    #   owner powers.
    def linked_group_owner?
      source.is_a?(::Group) && source.root? && access_level == ::Gitlab::Access::OWNER && user.human?
    end

    # @note The upsert skips model callbacks, so the Organization Administrator role is granted here, as
    #   Organizations::ActivateService does after a transfer.
    def grant_linked_organization_admin_role(organization_id)
      return unless ::Authz::Organizations::OwnerRoleSync.enabled?

      run_after_commit_or_now do
        ::Authz::Organizations::GrantOwnerRoleWorker.perform_async(organization_id, user_id)
      end
    end

    def linked_organization_id
      root_id = source.root_ancestor.id

      # Bulk adds create many members of one group in a request, so look the link up once.
      ::Gitlab::SafeRequestStore.fetch("organizations:linked_group:#{root_id}") do
        ::Organizations::LinkedGroup.organization_id_linked_to(root_id)
      end
    end
  end
end
