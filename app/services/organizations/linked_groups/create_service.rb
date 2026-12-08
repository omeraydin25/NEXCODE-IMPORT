# frozen_string_literal: true

module Organizations
  module LinkedGroups
    # Creates an Organization for a top-level group in the default Organization and links the group to it, so the
    # group's members become users of the new Organization. The group stays where it is. See
    # Organizations::LinkedGroup.
    class CreateService
      include Gitlab::Allowable

      def initialize(group:, current_user:)
        @group = group
        @current_user = current_user
      end

      def execute
        return error_disabled unless enabled?
        return error_not_root_group unless group.root?
        return error_not_in_default_organization unless in_default_organization?
        return error_insufficient_permissions unless can?(current_user, :update_group_organization, group)

        result = create_organization(group.path)
        result = create_organization(fallback_path) if result.error? && path_error?(result)
        return result if result.success?

        error(result.message, :organization_not_created)
      rescue ActiveRecord::RecordNotUnique
        # Another request linked the group between the validation and the insert.
        error(s_('Organization|Group is already linked to an organization.'), :group_already_linked)
      end

      private

      attr_reader :group, :current_user

      def enabled?
        ::Organizations::LinkedGroup.enabled_for?(group.organization)
      end

      def in_default_organization?
        ::Organizations::Organization.default?(group.organization_id)
      end

      def create_organization(path)
        ::Organizations::CreateService.new(
          current_user: current_user,
          params: {
            name: group.name,
            path: path,
            visibility_level: visibility_level,
            # Linking transfers nothing, so the confirm and activate steps of a transfer don't apply.
            state: :active,
            # Saved with the Organization in one transaction, so a failed link leaves no Organization behind.
            organization_linked_group: ::Organizations::LinkedGroup.new(group: group)
          }
        ).execute
      end

      # @note Organizations are only public or private, so an internal group gets a private Organization.
      def visibility_level
        group.public? ? Gitlab::VisibilityLevel::PUBLIC : Gitlab::VisibilityLevel::PRIVATE
      end

      # @note The group path may already be taken by another Organization, or be reserved for Organizations.
      def fallback_path
        "organization-#{group.id}"
      end

      def path_error?(result)
        result.message.to_s.include?('Path')
      end

      def error_disabled
        error(s_('Organization|Organization linked groups are disabled.'), :disabled)
      end

      def error_not_root_group
        error(s_('Organization|Only top-level groups can be linked to a new organization.'), :not_root_group)
      end

      def error_not_in_default_organization
        error(s_('Organization|Group is already in an organization.'), :not_in_default_organization)
      end

      def error_insufficient_permissions
        error(_('You have insufficient permissions to create an organization from this group.'),
          :insufficient_permissions)
      end

      def error(message, reason)
        ServiceResponse.error(message: Array(message), reason: reason)
      end
    end
  end
end
