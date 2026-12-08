# frozen_string_literal: true

module Types
  module PermissionTypes
    class Requirement < BasePermissionType
      graphql_name 'RequirementPermissions'
      description 'Check permissions for the current user on a requirement'

      authorize_granular_token parent_authorizes: :read_requirement

      abilities :read_requirement, :update_requirement,
        :admin_requirement, :create_requirement

      # Keeps the public destroyRequirement field; the permission behind it is delete_requirement.
      permission_field :destroy_requirement,
        resolver_method: :can_delete_requirement?,
        description: 'If `true`, the user can perform `delete_requirement` on this resource'

      def can_delete_requirement?
        Ability.allowed?(context[:current_user], :delete_requirement, object)
      end
    end
  end
end
