# frozen_string_literal: true

module Types
  module VirtualRegistries
    module Container
      module Cache
        class EntryType < ::Types::BaseObject
          graphql_name 'ContainerUpstreamCacheEntry'
          description 'Represents a cache entry for an upstream container registry.'

          authorize :read_virtual_registry
          authorize_granular_token permissions: :read_container_virtual_registry_upstream_cache_entry, boundary: :group,
            boundary_type: :group
          implements Types::VirtualRegistries::Cache::EntryInterface
        end
      end
    end
  end
end
