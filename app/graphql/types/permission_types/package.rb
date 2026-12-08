# frozen_string_literal: true

module Types
  module PermissionTypes
    class Package < BasePermissionType
      graphql_name 'PackagePermissions'

      # Keeps the public destroyPackage field; the permission behind it is delete_package.
      permission_field :destroy_package,
        resolver_method: :can_delete_package?,
        description: 'If `true`, the user can perform `delete_package` on this resource'

      def can_delete_package?
        Ability.allowed?(context[:current_user], :delete_package, object)
      end
    end
  end
end
