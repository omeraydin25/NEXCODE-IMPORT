# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Boards sidebar assignee Integration (GraphQL fixtures)', type: :request,
  feature_category: :planning_views do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include_context 'with unique board fixture ids'

  let_it_be(:group, freeze: false) { create(:group, :public, path: 'board-assignee-group') }
  let_it_be(:project, freeze: false) { create(:project, :public, namespace: group, path: 'board-assignee-project') }
  let_it_be(:user, freeze: false) do
    create(:user, name: 'Board Maintainer', username: 'board-maintainer', maintainer_of: project)
  end

  let_it_be(:developer, freeze: false) do
    create(:user, name: 'Board Developer', username: 'board-developer', developer_of: project)
  end

  let_it_be(:development, freeze: false) { create(:label, project: project, title: 'Development') }
  let_it_be(:board, freeze: false) { create(:board, project: project) }
  let_it_be(:list, freeze: false) { create(:list, board: board, label: development, position: 0) }

  let_it_be(:assigned_issue, freeze: false) do
    create(:labeled_issue, project: project, title: 'Assigned issue', assignees: [user], labels: [development],
      relative_position: 2)
  end

  let_it_be(:unassigned_issue, freeze: false) do
    create(:labeled_issue, project: project, title: 'Unassigned issue', labels: [development], relative_position: 1)
  end

  before do
    stub_licensed_features(multiple_issue_assignees: false)
  end

  base_output_path = 'graphql/boards/integration/sidebar_assignee/'

  def board_variables
    { fullPath: project.full_path, boardId: board.to_global_id.to_s, isGroup: false, isProject: true }
  end

  def record_list_issues(list_id)
    post_graphql(get_graphql_query_as_string('boards/graphql/lists_issues.query.graphql'), current_user: user,
      variables: board_variables.merge(id: list_id, first: 20))

    expect_graphql_errors_to_be_empty
  end

  def record_work_item(issue)
    allow_unlimited_graphql_complexity

    post_graphql(get_graphql_query_as_string('work_items/graphql/work_item_by_iid.query.graphql'),
      current_user: user, variables: { fullPath: project.full_path, iid: issue.iid.to_s })

    expect_graphql_errors_to_be_empty
  end

  def record_assignees_update(issue, assignees)
    post_graphql(get_graphql_query_as_string('work_items/graphql/update_work_item.mutation.graphql'),
      current_user: user, variables: {
        input: {
          id: issue.to_work_item_global_id.to_s,
          assigneesWidget: { assigneeIds: assignees.map { |assignee| assignee.to_global_id.to_s } }
        }
      })

    expect_graphql_errors_to_be_empty
  end

  # @note Another recording's project repoints the cached project, so the board lists can no longer
  #   be read back from the cache.
  def expect_project_query(query_path, variables, ee: false)
    post_graphql(get_graphql_query_as_string(query_path, ee: ee), current_user: user, variables: variables)

    expect_graphql_errors_to_be_empty
    expect(graphql_data.each_value.first['id']).to eq(project.to_global_id.to_s)
  end

  it "#{base_output_path}project_board.query.graphql.json" do
    expect_project_query('boards/graphql/project_board.query.graphql',
      { fullPath: project.full_path, boardId: board.to_global_id.to_s })
  end

  it "#{base_output_path}workspace_permissions.query.graphql.json" do
    expect_project_query('work_items/graphql/workspace_permissions.query.graphql', { fullPath: project.full_path })
  end

  it "#{base_output_path}ai_permissions_for_project.query.graphql.json" do
    expect_project_query('work_items/graphql/ai_permissions_for_project.query.graphql', { fullPath: project.full_path })
  end

  it "#{base_output_path}get_project_root_ref.query.graphql.json" do
    expect_project_query('work_items/graphql/get_project_root_ref.query.graphql',
      { projectFullPath: project.full_path })
  end

  it "#{base_output_path}get_duo_workflow_status_check.query.graphql.json" do
    expect_project_query('ai/graphql/get_duo_workflow_status_check.query.graphql', { projectPath: project.full_path },
      ee: true)
  end

  it "#{base_output_path}list_issues.query.graphql.json" do
    post_graphql(get_graphql_query_as_string('boards/graphql/board_lists.query.graphql', ee: true),
      current_user: user, variables: board_variables)

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, :id)).to include(list.to_global_id.to_s)
  end

  it "#{base_output_path}lists_issues_development.query.graphql.json" do
    record_list_issues(list.to_global_id.to_s)

    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :issues, :nodes, :title))
      .to match_array(['Unassigned issue', 'Assigned issue'])
  end

  it "#{base_output_path}lists_issues_backlog.query.graphql.json" do
    record_list_issues(board.lists.backlog.first.to_global_id.to_s)

    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :listType)).to eq('backlog')
    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :issues, :nodes)).to be_empty
  end

  it "#{base_output_path}lists_issues_closed.query.graphql.json" do
    record_list_issues(board.lists.closed.first.to_global_id.to_s)

    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :listType)).to eq('closed')
    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :issues, :nodes)).to be_empty
  end

  it "#{base_output_path}work_item_assigned.query.graphql.json" do
    record_work_item(assigned_issue)

    expect(graphql_dig_at(graphql_data, :namespace, :work_item, :features, :assignees, :assignees, :nodes, :name))
      .to eq(['Board Maintainer'])
  end

  it "#{base_output_path}work_item_unassigned.query.graphql.json" do
    record_work_item(unassigned_issue)

    expect(graphql_dig_at(graphql_data, :namespace, :work_item, :features, :assignees, :assignees, :nodes)).to be_empty
  end

  it "#{base_output_path}workspace_autocomplete_users_search.query.graphql.json" do
    post_graphql(get_graphql_query_as_string('graphql_shared/queries/workspace_autocomplete_users.query.graphql'),
      current_user: user, variables: { fullPath: project.full_path, search: '', isProject: true })

    expect_graphql_errors_to_be_empty
  end

  it "#{base_output_path}current_user.query.graphql.json" do
    post_graphql(get_graphql_query_as_string('graphql_shared/queries/current_user.query.graphql'), current_user: user)

    expect_graphql_errors_to_be_empty
  end

  # Each recording is Rails' response to one assignee change the spec makes from the drawer.
  {
    'assign_developer' => [:unassigned_issue, [:developer]],
    'assign_self' => [:unassigned_issue, [:user]],
    'unassign' => [:assigned_issue, []]
  }.each do |name, (issue_name, assignee_names)|
    it "#{base_output_path}update_work_item_#{name}.mutation.graphql.json" do
      assignees = assignee_names.map { |assignee_name| public_send(assignee_name) }

      record_assignees_update(public_send(issue_name), assignees)

      expect(graphql_dig_at(graphql_data, :work_item_update, :work_item, :features, :assignees, :assignees, :nodes))
        .to match_array(assignees.map { |assignee| a_hash_including('name' => assignee.name) })
    end
  end
end
