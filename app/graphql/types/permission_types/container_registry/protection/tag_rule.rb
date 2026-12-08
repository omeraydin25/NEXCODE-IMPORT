# frozen_string_literal: true

module Types
  module PermissionTypes
    module ContainerRegistry
      module Protection
        class TagRule < BasePermissionType
          graphql_name 'ContainerRegistryProtectionTagRulePermissions'

          authorize_granular_token permissions: :read_container_registry_protection_tag_rule, boundary: :project,
            boundary_type: :project

          # Keeps the public destroyContainerRegistryProtectionTagRule field; the permission behind it is
          # delete_container_registry_protection_tag_rule.
          permission_field :destroy_container_registry_protection_tag_rule,
            resolver_method: :can_delete_container_registry_protection_tag_rule?,
            description: 'If `true`, the user can perform `delete_container_registry_protection_tag_rule` ' \
              'on this resource'

          def can_delete_container_registry_protection_tag_rule?
            Ability.allowed?(context[:current_user], :delete_container_registry_protection_tag_rule, object)
          end
        end
      end
    end
  end
end
