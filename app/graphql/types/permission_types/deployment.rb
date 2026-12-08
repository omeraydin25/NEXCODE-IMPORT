# frozen_string_literal: true

module Types
  module PermissionTypes
    class Deployment < BasePermissionType
      graphql_name 'DeploymentPermissions'

      authorize_granular_token parent_authorizes: :read_deployment

      ability_field :update_deployment, calls_gitaly: true

      # Keeps the public destroyDeployment field; the permission behind it is delete_deployment.
      permission_field :destroy_deployment,
        resolver_method: :can_delete_deployment?,
        description: 'If `true`, the user can perform `delete_deployment` on this resource'

      def can_delete_deployment?
        Ability.allowed?(context[:current_user], :delete_deployment, object)
      end
    end
  end
end

Types::PermissionTypes::Deployment.prepend_mod_with('Types::PermissionTypes::Deployment')
