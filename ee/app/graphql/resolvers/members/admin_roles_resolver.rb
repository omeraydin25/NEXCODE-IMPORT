# frozen_string_literal: true

module Resolvers
  module Members
    class AdminRolesResolver < MemberRoles::RolesResolver
      type Types::Members::AdminMemberRoleType, null: true

      private

      # @note usersCount is batched in AdminMemberRoleType, so the members count scopes in super aren't needed.
      # @param member_roles [ActiveRecord::Relation]
      # @return [ActiveRecord::Relation]
      def apply_selected_field_scopes(member_roles)
        return member_roles unless selects_field?(:ldap_admin_role_links)

        member_roles.with_ldap_admin_role_links
      end

      def roles_finder
        ::Members::AdminRolesFinder
      end
    end
  end
end
