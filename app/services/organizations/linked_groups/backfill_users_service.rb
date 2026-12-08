# frozen_string_literal: true

module Organizations
  module LinkedGroups
    # Adds the existing members of an Organization's linked group, its subgroups and its projects as users of
    # the Organization, and makes owners of the linked group owners of the Organization. New members join through
    # Organizations::LinkedGroupMember; this covers those who joined before the link. Safe to rerun: existing users
    # keep their access level, except that owners of the linked group are promoted. Bots and service accounts join
    # as default users, as in Organizations::LinkedGroupMember.
    class BackfillUsersService
      include Organizations::OrganizationUsersBackfill

      def initialize(organization)
        @organization = organization
      end

      def execute
        return ServiceResponse.error(message: 'Organization linked groups are disabled') unless enabled?

        group = organization.organization_linked_group&.group
        return ServiceResponse.error(message: 'Organization has no linked group') unless group

        owner_user_ids = upsert_organization_owners_of([group.id])
        backfill_members_for(group.self_and_descendants, GroupMember)
        backfill_members_for(group.all_projects, ProjectMember)
        grant_organization_admin_roles if owner_user_ids.any?

        ServiceResponse.success
      end

      private

      attr_reader :organization

      # @note The upserts skip model callbacks, so the owners' Organization Administrator role is granted here, as
      #   Organizations::ActivateService does after a transfer.
      def grant_organization_admin_roles
        return unless ::Authz::Organizations::OwnerRoleSync.enabled?

        ::Authz::Organizations::GrantOwnerRoleWorker.perform_async(organization.id)
      end

      def enabled?
        ::Organizations::LinkedGroup.enabled_for?(organization)
      end
    end
  end
end
