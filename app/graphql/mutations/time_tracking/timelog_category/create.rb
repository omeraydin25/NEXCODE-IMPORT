# frozen_string_literal: true

module Mutations
  # rubocop:disable Gitlab/BoundedContexts -- the TimeTracking module already exists and holds the other timelog category code as well
  module TimeTracking
    module TimelogCategory
      class Create < BaseMutation
        graphql_name 'TimelogCategoryCreate'

        field :timelog_category,
          ::Types::TimeTracking::TimelogCategoryType,
          null: true,
          description: 'Timelog category created.'

        argument :namespace_id, ::Types::GlobalIDType[::Namespace],
          required: true,
          description: 'Namespace for the timelog category.'

        argument :name, GraphQL::Types::String,
          required: true,
          description: 'Name of the timelog category.'

        argument :description, GraphQL::Types::String,
          required: false,
          description: 'Description of the timelog category.'

        authorize :create_timelog_category

        authorize_granular_token permissions: :create_timelog_category,
          boundaries: [
            { boundary_argument: :namespace_id, boundary: :project, boundary_type: :project },
            { boundary_argument: :namespace_id, boundary_type: :group }
          ]

        def resolve(namespace_id:, **args)
          namespace = authorized_find!(id: namespace_id)

          result = ::TimeTracking::TimelogCategories::CreateService.new(
            namespace: namespace,
            current_user: current_user,
            params: args
          ).execute

          { timelog_category: result.payload[:timelog_category], errors: result.errors }
        end
      end
    end
  end
  # rubocop:enable Gitlab/BoundedContexts
end
