# frozen_string_literal: true

module Mutations
  module Boards
    module EpicLists
      class Update < ::Mutations::Boards::Lists::BaseUpdate
        graphql_name 'UpdateEpicBoardList'

        authorize_granular_token permissions: :update_epic_board_list, boundary_argument: :list_id,
          boundary: :group, boundary_type: :group

        argument :list_id, Types::GlobalIDType[::Boards::EpicList],
          required: true,
          description: 'Global ID of the epic list.'

        field :list,
          Types::Boards::EpicListType,
          null: true,
          description: 'Mutated epic list.'

        def resolve(list_id:, **args)
          super(list: load_list(list_id), **args)
        end

        private

        def load_list(list_id)
          list = Gitlab::Graphql::Lazy.force(GitlabSchema.find_by_gid(list_id))
          raise GraphQL::ExecutionError, "No object found for `listId: #{list_id.to_s.inspect}`" unless list

          list
        end

        def update_list(list, args)
          service = ::Boards::EpicLists::UpdateService.new(list.board, current_user, args)
          service.execute(list)
        end

        def can_read_list?(list)
          Ability.allowed?(current_user, :read_epic_board_list, list.board)
        end
      end
    end
  end
end
