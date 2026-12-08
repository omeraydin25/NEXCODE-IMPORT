# frozen_string_literal: true

module Types
  # rubocop: disable Graphql/AuthorizeTypes
  class BoardListType < BaseObject
    graphql_name 'BoardList'
    description 'Represents a list for an issue board'

    authorize_granular_token permissions: :read_issue_board_list,
      boundaries: [
        { boundary: :project, boundary_type: :project },
        { boundary: :group, boundary_type: :group }
      ]

    include Gitlab::Utils::StrongMemoize

    alias_method :list, :object

    field :id, GraphQL::Types::ID,
      null: false,
      description: 'ID (global ID) of the list.'

    field :collapsed, GraphQL::Types::Boolean, null: true,
      description: 'Indicates if the list is collapsed for the user.'
    field :issues_count, GraphQL::Types::Int, null: true,
      description: 'Count of issues in the list, or `null` when the count exceeds the time limit.'
    field :label, Types::LabelType, null: true,
      description: 'Label of the list.'
    field :list_type, GraphQL::Types::String, null: false,
      description: 'Type of the list.'
    field :position, GraphQL::Types::Int, null: true,
      description: 'Position of list within the board.'
    field :title, GraphQL::Types::String, null: false,
      description: 'Title of the list.'

    field :issues,
      ::Types::IssueType.connection_type,
      null: true,
      description: 'Board issues.',
      late_extensions: [Gitlab::Graphql::Board::IssuesConnectionExtension],
      resolver: ::Resolvers::BoardListIssuesResolver

    def issues_count
      metadata[:size]
    end

    def collapsed
      object.collapsed?(context[:current_user])
    end

    def metadata
      strong_memoize(:metadata) do
        params = (context[:issue_filters] || {}).merge(board_id: list.board_id, id: list.id)
        parent = list.board.resource_parent
        service = ::Boards::Issues::ListService.new(parent, current_user, params)

        if Feature.enabled?(:board_list_count_time_limit, parent.root_ancestor)
          time_limited_metadata(service)
        else
          service.metadata
        end
      end
    end

    # board lists have a data dependency on label - so we batch load them here
    def title
      BatchLoader::GraphQL.for(object).batch do |lists, callback|
        ActiveRecord::Associations::Preloader.new(records: lists, associations: :label).call

        # all list titles are preloaded at this point
        lists.each { |list| callback.call(list, list.title) }
      end
    end

    private

    def time_limited_metadata(service)
      ApplicationRecord.with_fast_read_statement_timeout { service.metadata } # rubocop:disable Performance/ActiveRecordSubtransactionMethods -- this is called outside a transaction
    rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- used with fast_read_statement_timeout so a slow count returns null instead of failing the request
      Gitlab::ErrorTracking.log_exception(
        e,
        { Labkit::Fields::ADDITIONAL_DETAILS => 'board_list_time_limited_metadata',
          board_id: list.board_id, list_id: list.id }.merge(count_parent_log_fields)
      )
      {}
    end

    def count_parent_log_fields
      board = list.board

      if board.group_board?
        { Labkit::Fields::GL_NAMESPACE_ID => board.group_id }
      else
        { Labkit::Fields::GL_PROJECT_ID => board.project_id }
      end
    end
  end
  # rubocop: enable Graphql/AuthorizeTypes
end

Types::BoardListType.prepend_mod_with('Types::BoardListType')
