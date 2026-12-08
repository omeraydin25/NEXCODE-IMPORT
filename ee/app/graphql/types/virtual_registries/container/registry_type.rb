# frozen_string_literal: true

module Types
  module VirtualRegistries
    module Container
      class RegistryType < ::Types::BaseObject
        graphql_name 'ContainerRegistry'
        description 'Represents a container virtual registry'

        authorize :read_virtual_registry
        authorize_granular_token permissions: :read_container_virtual_registry, boundary: :group, boundary_type: :group
        connection_type_class ::Types::CountableConnectionType

        implements Types::VirtualRegistries::RegistryInterface

        alias_method :registry, :object
      end
    end
  end
end
