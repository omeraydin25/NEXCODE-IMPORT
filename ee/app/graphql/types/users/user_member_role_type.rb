# frozen_string_literal: true

module Types
  module Users
    class UserMemberRoleType < BaseObject
      graphql_name 'UserMemberRole'

      authorize :admin_member_role
      authorize_granular_token permissions: :read_admin_role, boundary: :instance, boundary_type: :instance,
        assignable_when: [:admin]

      field :id,
        type: ::Types::GlobalIDType, null: false, description: 'Global ID of the user member role association.'

      field :member_role, ::Types::MemberRoles::MemberRoleType,
        null: true,
        description: 'Member Role to which the user belongs. ' \
          'Null when admin roles are read from `admin_roles`. Use `adminRole` instead.'

      field :admin_role, ::Types::Members::AdminMemberRoleType,
        null: true,
        experiment: { milestone: '19.7' },
        description: 'Admin role assigned to the user.'

      field :user, UserType,
        null: false, description: 'User to which the member role belongs.'

      def member_role
        object.member_role if object.is_a?(::Users::UserMemberRole)
      end

      def admin_role
        object.is_a?(::Authz::UserAdminRole) ? object.admin_role : object.member_role
      end
    end
  end
end
