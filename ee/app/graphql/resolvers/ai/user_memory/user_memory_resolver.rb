# frozen_string_literal: true

module Resolvers
  module Ai
    module UserMemory
      class UserMemoryResolver < BaseResolver
        type ::Types::Ai::UserMemory::UserMemoryType, null: true

        argument :namespace_id, ::Types::GlobalIDType[::Namespace],
          required: false,
          description: 'Global ID of the root namespace (top-level group) to scope the memory. ' \
            'On self-managed, the namespace\'s organization is used as the actual container. ' \
            'Exactly one of `namespaceId` or `organizationId` is required.'

        argument :organization_id, ::Types::GlobalIDType[::Organizations::Organization],
          required: false,
          description: 'Global ID of the organization to scope the memory. Self-managed only. ' \
            'Exactly one of `namespaceId` or `organizationId` is required.'

        validates exactly_one_of: [:namespace_id, :organization_id]

        def resolve(namespace_id: nil, organization_id: nil)
          return unless ::Feature.enabled?(:duo_user_memory, current_user)

          ::Gitlab::Graphql::Lazy.with_value(GitlabSchema.find_by_gid(namespace_id || organization_id)) do |scope|
            next if scope.is_a?(::Namespace) && !(scope.root? && scope.group_namespace?)

            ::Ai::UserMemory::Service.new(current_user).find(scope)
          end
        end
      end
    end
  end
end
