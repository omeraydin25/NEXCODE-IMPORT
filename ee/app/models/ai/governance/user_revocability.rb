# frozen_string_literal: true

module Ai
  module Governance
    # Decides whether an Owner of a top-level group can revoke the credentials of a user.
    # The revokes are instance-wide, so the user must belong to the group.
    class UserRevocability
      def initialize(user:, group:, current_user:)
        @user = user
        @group = group
        @current_user = current_user
      end

      # @note GitLab.com: enterprise users only. Self-managed: members of the group or a subgroup, not through a share.
      #   Never admins, auditors or bots other than the group's service accounts, unless they revoke themselves.
      # @return [Symbol, nil] nil, `:user_missing`, `:instance_wide_user`, `:not_enterprise_user` or `:not_member`
      def reason
        return :user_missing unless user
        return if user == current_user
        return :instance_wide_user if instance_wide_user?
        return if group_service_account?

        if gitlab_com?
          :not_enterprise_user unless user.managed_by_group?(group)
        else
          :not_member unless group.member_of_self_or_descendant?(user)
        end
      end

      private

      attr_reader :user, :group, :current_user

      def instance_wide_user?
        user.can_access_admin_area? || user.auditor? || (!user.human? && !group_service_account?)
      end

      def group_service_account?
        user.service_account? && user.provisioned_by_group&.root_ancestor == group
      end

      def gitlab_com?
        ::Gitlab::Saas.feature_available?(:group_credentials_inventory)
      end
    end
  end
end
