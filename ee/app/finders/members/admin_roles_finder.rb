# frozen_string_literal: true

module Members
  class AdminRolesFinder < MemberRoles::RolesFinder
    # @note Pass `from_member_roles: true` to keep reading member_roles while the flag is on,
    #   for callers that still present MemberRole attributes.
    # @return [ActiveRecord::Relation]
    def execute
      return super unless read_admin_roles_table?
      return ::Authz::AdminRole.none unless current_user && License.feature_available?(:custom_roles)

      validate_arguments!

      return ::Authz::AdminRole.none unless can_return_admin_roles?

      items = ::Authz::AdminRole.all
      items = items.id_in(params[:id]) if params[:id].present?

      sort(items)
    end

    private

    def member_roles
      can_return_admin_roles? ? MemberRole.admin : MemberRole.none
    end

    def validate_arguments!
      return if Ability.allowed?(current_user, :read_admin_role)

      super
    end

    def read_admin_roles_table?
      !params[:from_member_roles] && Feature.enabled?(:extract_admin_roles_from_member_roles, :instance)
    end
  end
end
