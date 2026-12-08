# frozen_string_literal: true

module Types
  module PermissionTypes
    class ContainerRepository < BasePermissionType
      graphql_name 'ContainerRepositoryPermissions'

      ability_field :delete_container_image,
        name: 'destroy_container_repository',
        resolver_method: :delete_container_image
    end
  end
end
