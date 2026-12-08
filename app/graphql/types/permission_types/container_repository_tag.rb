# frozen_string_literal: true

module Types
  module PermissionTypes
    class ContainerRepositoryTag < BasePermissionType
      graphql_name 'ContainerRepositoryTagPermissions'

      ability_field :delete_container_repository_tag,
        name: 'destroy_container_repository_tag',
        resolver_method: :delete_container_repository_tag
    end
  end
end
