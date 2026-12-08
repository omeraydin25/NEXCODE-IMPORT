# frozen_string_literal: true

module Types
  module PermissionTypes
    module Projects
      class PathLock < BasePermissionType
        graphql_name 'PathLockPermissions'

        authorize_granular_token parent_authorizes: :read_code

        ability_field :delete_path_lock
        ability_field :destroy_path_lock,
          description: 'If `true`, the user can perform `delete_path_lock` on this resource. ' \
            'Use `deletePathLock` instead.'

        # @note destroy_path_lock was replaced by delete_path_lock. The field stays so API clients keep working.
        def destroy_path_lock
          delete_path_lock
        end
      end
    end
  end
end
