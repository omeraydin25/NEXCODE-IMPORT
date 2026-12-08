# frozen_string_literal: true

module EE
  module Members
    module ScheduleDeletionService
      extend ::Gitlab::Utils::Override

      private

      # @note Under the instance-wide LDAP or SAML membership lock only administrators remove members.
      #   SCIM deprovisioning and dormant member removal run as the admin bot, so they still pass.
      override :authorized?
      def authorized?
        return false if root_namespace.instance_membership_lock_applies? && !scheduled_by.can_admin_all_resources?

        super
      end
    end
  end
end
