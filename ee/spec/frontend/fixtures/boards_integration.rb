# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Boards list management Integration (GraphQL fixtures)', type: :request,
  feature_category: :planning_views do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include_context 'with unique board fixture ids'

  let_it_be(:group) { create(:group, :nested, :public) }
  let_it_be(:project) { create(:project, :public, namespace: group) }
  let_it_be(:group_board) { create(:board, group: group, name: 'Board1') }
  let_it_be(:project_board) { create(:board, project: project, name: 'Board1') }
  let_it_be(:user) do
    create(:user, name: 'Board Owner', username: 'board-owner', maintainer_of: project, owner_of: group)
  end

  let_it_be(:group_label) { create(:group_label, group: group, title: 'Frontend') }
  let_it_be(:group_label_2) { create(:group_label, group: group, title: 'Backend') }
  let_it_be(:project_label) { create(:label, project: project, title: 'Bug') }

  let_it_be(:issue) { create(:labeled_issue, project: project, title: 'Labeled issue', labels: [group_label]) }

  let_it_be(:milestone) { create(:milestone, group: group, title: '16.0') }
  let_it_be(:iterations_cadence) { create(:iterations_cadence, group: group, title: 'Sprint Cadence') }
  let_it_be(:iteration) do
    create(:iteration, :with_title, title: 'Sprint 1', iterations_cadence: iterations_cadence)
  end

  let_it_be(:system_defined_status) { build(:work_item_system_defined_status, :to_do) }

  before do
    stub_licensed_features(
      board_milestone_lists: true,
      board_assignee_lists: true,
      board_iteration_lists: true,
      board_status_lists: true,
      work_item_status: true
    )
  end

  base_output_path = 'graphql/boards/integration/'

  def project_board_query
    get_graphql_query_as_string('boards/graphql/project_board.query.graphql')
  end

  def group_board_query
    get_graphql_query_as_string('boards/graphql/group_board.query.graphql')
  end

  def list_issues_query
    get_graphql_query_as_string('boards/graphql/board_lists.query.graphql', ee: true)
  end

  def lists_issues_query
    get_graphql_query_as_string('boards/graphql/lists_issues.query.graphql')
  end

  def board_labels_query
    get_graphql_query_as_string('boards/graphql/board_labels.query.graphql')
  end

  def project_board_milestones_query
    get_graphql_query_as_string('boards/graphql/project_board_milestones.query.graphql')
  end

  def group_board_milestones_query
    get_graphql_query_as_string('boards/graphql/group_board_milestones.query.graphql')
  end

  def users_autocomplete_query
    get_graphql_query_as_string('graphql_shared/queries/users_autocomplete.query.graphql')
  end

  def search_iterations_query
    get_graphql_query_as_string('work_items/list/graphql/search_iterations.query.graphql', ee: true)
  end

  def create_list_mutation
    get_graphql_query_as_string('boards/graphql/board_list_create.mutation.graphql', ee: true)
  end

  def group_board_variables(board)
    { fullPath: group.full_path, boardId: board.to_global_id.to_s }
  end

  def group_lists_variables(board)
    { **group_board_variables(board), isGroup: true, isProject: false }
  end

  def project_board_variables(board)
    { fullPath: project.full_path, boardId: board.to_global_id.to_s }
  end

  def project_lists_variables(board)
    { **project_board_variables(board), isGroup: false, isProject: true }
  end

  describe GraphQL::Query, 'board metadata' do
    it "#{base_output_path}project_board.query.graphql.json" do
      post_graphql(project_board_query, current_user: user,
        variables: { fullPath: project.full_path, boardId: project_board.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}group_board.query.graphql.json" do
      post_graphql(group_board_query, current_user: user,
        variables: { fullPath: group.full_path, boardId: group_board.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'lists' do
    it "#{base_output_path}list_issues_project.query.graphql.json" do
      post_graphql(list_issues_query, current_user: user,
        variables: {
          fullPath: project.full_path, boardId: project_board.to_global_id.to_s,
          isGroup: false, isProject: true
        })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}list_issues_group.query.graphql.json" do
      post_graphql(list_issues_query, current_user: user,
        variables: {
          fullPath: group.full_path, boardId: group_board.to_global_id.to_s,
          isGroup: true, isProject: false
        })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'lists issues' do
    let_it_be(:project_label_list) { create(:list, board: project_board, label: group_label, position: 1) }
    let_it_be(:project_empty_list) { create(:list, board: project_board, label: project_label, position: 2) }

    it "#{base_output_path}lists_issues_with_issue.query.graphql.json" do
      post_graphql(lists_issues_query, current_user: user,
        variables: {
          fullPath: project.full_path, boardId: project_board.to_global_id.to_s,
          id: project_label_list.to_global_id.to_s, isGroup: false, isProject: true, first: 20
        })

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :issues, :nodes)).not_to be_empty
    end

    it "#{base_output_path}lists_issues_empty.query.graphql.json" do
      post_graphql(lists_issues_query, current_user: user,
        variables: {
          fullPath: project.full_path, boardId: project_board.to_global_id.to_s,
          id: project_empty_list.to_global_id.to_s, isGroup: false, isProject: true, first: 20
        })

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :issues, :nodes)).to be_empty
    end
  end

  describe GraphQL::Query, 'labels' do
    it "#{base_output_path}board_labels_project.query.graphql.json" do
      post_graphql(board_labels_query, current_user: user,
        variables: { fullPath: project.full_path, searchTerm: '', isGroup: false, isProject: true })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}board_labels_group.query.graphql.json" do
      post_graphql(board_labels_query, current_user: user,
        variables: { fullPath: group.full_path, searchTerm: '', isGroup: true, isProject: false })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'milestones' do
    it "#{base_output_path}project_board_milestones.query.graphql.json" do
      post_graphql(project_board_milestones_query, current_user: user,
        variables: { fullPath: project.full_path, searchTerm: '' })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}group_board_milestones.query.graphql.json" do
      post_graphql(group_board_milestones_query, current_user: user,
        variables: { fullPath: group.full_path, searchTerm: '' })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'assignees' do
    it "#{base_output_path}users_autocomplete_project.query.graphql.json" do
      post_graphql(users_autocomplete_query, current_user: user,
        variables: { fullPath: project.full_path, search: '', isProject: true })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}users_autocomplete_group.query.graphql.json" do
      post_graphql(users_autocomplete_query, current_user: user,
        variables: { fullPath: group.full_path, search: '', isProject: false })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'iterations' do
    it "#{base_output_path}search_iterations_project.query.graphql.json" do
      post_graphql(search_iterations_query, current_user: user,
        variables: { fullPath: project.full_path, search: '', isProject: true })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}search_iterations_group.query.graphql.json" do
      post_graphql(search_iterations_query, current_user: user,
        variables: { fullPath: group.full_path, search: '', isProject: false })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'create list mutation' do
    it "#{base_output_path}board_list_create_label.mutation.graphql.json" do
      post_graphql(create_list_mutation, current_user: user,
        variables: { boardId: project_board.to_global_id.to_s, labelId: group_label.to_global_id.to_s,
                     position: nil })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}board_list_create_milestone.mutation.graphql.json" do
      post_graphql(create_list_mutation, current_user: user,
        variables: { boardId: project_board.to_global_id.to_s, milestoneId: milestone.to_global_id.to_s,
                     position: nil })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}board_list_create_assignee.mutation.graphql.json" do
      post_graphql(create_list_mutation, current_user: user,
        variables: { boardId: project_board.to_global_id.to_s, assigneeId: user.to_global_id.to_s,
                     position: nil })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}board_list_create_iteration.mutation.graphql.json" do
      post_graphql(create_list_mutation, current_user: user,
        variables: { boardId: project_board.to_global_id.to_s, iterationId: iteration.to_global_id.to_s,
                     position: nil })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}board_list_create_status.mutation.graphql.json" do
      post_graphql(create_list_mutation, current_user: user,
        variables: { boardId: project_board.to_global_id.to_s,
                     statusId: system_defined_status.to_global_id.to_s, position: nil })

      expect_graphql_errors_to_be_empty
    end
  end

  describe GraphQL::Query, 'multiple group boards' do
    let_it_be(:group_board_2) { create(:board, group: group, name: 'Board2') }

    before do
      stub_licensed_features(multiple_group_issue_boards: true)
    end

    it "#{base_output_path}group_boards.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/group_boards.query.graphql'),
        current_user: user, variables: { fullPath: group.full_path })

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :group, :boards, :nodes, :name)).to eq(%w[Board1 Board2])
    end

    it "#{base_output_path}group_recent_boards.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/group_recent_boards.query.graphql'),
        current_user: user, variables: { fullPath: group.full_path })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}group_board_2.query.graphql.json" do
      post_graphql(group_board_query, current_user: user, variables: group_board_variables(group_board_2))

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('Board2')
    end

    it "#{base_output_path}list_issues_group_2.query.graphql.json" do
      post_graphql(list_issues_query, current_user: user, variables: group_lists_variables(group_board_2))

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, :listType)).to eq(%w[backlog closed])
    end

    # The app switches to the created board, so its metadata and lists are recorded with it.
    it "#{base_output_path}group_board_created.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/board_create.mutation.graphql'),
        current_user: user, variables: { input: { name: 'This is a new board', groupPath: group.full_path } })
      expect_graphql_errors_to_be_empty
      store_frontend_fixture(json_response.to_json, "#{base_output_path}create_board.mutation.graphql.json")
      created = Board.find(GlobalID.parse(graphql_dig_at(graphql_data, :createBoard, :board, :id)).model_id)

      post_graphql(list_issues_query, current_user: user, variables: group_lists_variables(created))
      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, :listType)).to eq(%w[backlog closed])
      store_frontend_fixture(json_response.to_json, "#{base_output_path}list_issues_group_created.query.graphql.json")

      post_graphql(group_board_query, current_user: user, variables: group_board_variables(created))

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('This is a new board')
    end

    it "#{base_output_path}destroy_board.mutation.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/board_destroy.mutation.graphql'),
        current_user: user, variables: { id: group_board.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
      expect(Board.exists?(group_board.id)).to be(false)
    end
  end

  describe GraphQL::Query, 'multiple project boards' do
    let_it_be(:project_board_2) { create(:board, project: project, name: 'Board2') }

    it "#{base_output_path}project_boards.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/project_boards.query.graphql'),
        current_user: user, variables: { fullPath: project.full_path })

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :project, :boards, :nodes, :name)).to eq(%w[Board1 Board2])
    end

    it "#{base_output_path}project_recent_boards.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/project_recent_boards.query.graphql'),
        current_user: user, variables: { fullPath: project.full_path })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_board_2.query.graphql.json" do
      post_graphql(project_board_query, current_user: user, variables: project_board_variables(project_board_2))

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('Board2')
    end

    it "#{base_output_path}list_issues_project_2.query.graphql.json" do
      post_graphql(list_issues_query, current_user: user, variables: project_lists_variables(project_board_2))

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, :listType)).to eq(%w[backlog closed])
    end

    # The app switches to the created board, so its metadata and lists are recorded with it.
    it "#{base_output_path}project_board_created.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/board_create.mutation.graphql'),
        current_user: user, variables: { input: { name: 'This is a new board', projectPath: project.full_path } })
      expect_graphql_errors_to_be_empty
      store_frontend_fixture(json_response.to_json, "#{base_output_path}create_project_board.mutation.graphql.json")
      created = Board.find(GlobalID.parse(graphql_dig_at(graphql_data, :createBoard, :board, :id)).model_id)
      expect(created.project).to eq(project)

      post_graphql(list_issues_query, current_user: user, variables: project_lists_variables(created))
      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, :listType)).to eq(%w[backlog closed])
      store_frontend_fixture(json_response.to_json, "#{base_output_path}list_issues_project_created.query.graphql.json")

      post_graphql(project_board_query, current_user: user, variables: project_board_variables(created))

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('This is a new board')
    end
  end
end
