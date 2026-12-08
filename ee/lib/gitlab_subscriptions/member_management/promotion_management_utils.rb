# frozen_string_literal: true

module GitlabSubscriptions
  module MemberManagement
    module PromotionManagementUtils
      include ::GitlabSubscriptions::SubscriptionHelper
      include ::GitlabSubscriptions::BillableUsersUtils

      def member_promotion_management_enabled?
        return false unless promotion_management_settings_enabled?

        member_promotion_management_feature_available?
      end

      def member_promotion_management_feature_available?
        return false if gitlab_com_subscription?

        exclude_guests?
      end

      def promotion_management_required_for_role?(new_access_level:, member_role_id: nil)
        return false unless member_promotion_management_enabled?

        sm_billable_role_change?(role: new_access_level, member_role_id: member_role_id)
      end

      def trigger_event_to_promote_pending_members!(member)
        return unless member_promotion_management_enabled?
        return unless member_eligible_for_admin_event?(member)

        return unless ::GitlabSubscriptions::MemberManagement::MemberApproval
                        .pending_member_approvals_for_user(member.user_id)
                        .exists?

        # This runs in system sync flows (group and LDAP sync) that have no
        # acting admin, so current_user is nil. In group sync #current_user is
        # the member being synced, not an admin, so it must not be used here.
        ::Gitlab::EventStore.publish(
          ::Members::MembershipModifiedByAdminCloudEvent.build(
            member: member,
            current_user: nil
          )
        )
      end

      private

      def member_eligible_for_admin_event?(member)
        return false unless member.present?
        return false unless member.persisted?
        return false unless member.errors.empty?
        return false unless member.user_id.present?

        promotion_management_required_for_role?(
          new_access_level: member.access_level,
          member_role_id: member.member_role_id
        )
      end

      def promotion_management_settings_enabled?
        ::Gitlab::CurrentSettings.enable_member_promotion_management?
      end

      def exclude_guests?
        License.current&.exclude_guests_from_active_count?
      end
    end
  end
end
