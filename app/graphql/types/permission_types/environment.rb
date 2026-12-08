# frozen_string_literal: true

module Types
  module PermissionTypes
    class Environment < BasePermissionType
      graphql_name 'EnvironmentPermissions'

      authorize_granular_token parent_authorizes: :read_environment

      abilities :update_environment, :stop_environment

      # Keeps the public destroyEnvironment field; the permission behind it is delete_environment.
      permission_field :destroy_environment, resolver_method: :can_delete_environment?

      def can_delete_environment?
        Ability.allowed?(context[:current_user], :delete_environment, object)
      end
    end
  end
end
