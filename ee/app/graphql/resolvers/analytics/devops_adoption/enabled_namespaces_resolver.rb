# frozen_string_literal: true

module Resolvers
  module Analytics
    module DevopsAdoption
      class EnabledNamespacesResolver < BaseResolver
        include Gitlab::Graphql::Authorize::AuthorizeResource
        include Gitlab::Allowable
        include LooksAhead

        authorize_granular_token permissions: :read_devops_adoption,
          boundaries: [
            { boundary_argument: :display_namespace_id, boundary_type: :group },
            { boundary: :instance, boundary_type: :instance, assignable_when: [:admin] }
          ]

        type Types::Analytics::DevopsAdoption::EnabledNamespaceType.connection_type, null: true

        argument :display_namespace_id, ::Types::GlobalIDType[::Namespace],
          required: false,
          description: 'Filter by display namespace.'

        def resolve_with_lookahead(display_namespace_id: nil, **)
          display_namespace_id = GlobalID.parse(display_namespace_id)
          display_namespace = Gitlab::Graphql::Lazy.force(GitlabSchema.find_by_gid(display_namespace_id))

          authorize!(display_namespace)

          apply_lookahead(finder_class.new(current_user, params: { display_namespace: display_namespace }).execute)
        end

        def unconditional_includes
          [:display_namespace]
        end

        private

        def finder_class
          ::Analytics::DevopsAdoption::EnabledNamespacesFinder
        end

        def authorize!(display_namespace)
          display_namespace ? authorize_with_namespace!(display_namespace) : authorize_global!
        end

        def authorize_global!
          raise_resource_not_available_error! unless can?(current_user, :view_instance_devops_adoption)
        end

        def authorize_with_namespace!(display_namespace)
          raise_resource_not_available_error! unless can?(current_user, :view_group_devops_adoption, display_namespace)
        end
      end
    end
  end
end
