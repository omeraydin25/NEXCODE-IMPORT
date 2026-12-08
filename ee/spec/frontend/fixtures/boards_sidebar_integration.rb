# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Boards sidebar Integration (GraphQL fixtures)', type: :request, feature_category: :planning_views do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include_context 'with unique board fixture ids'

  let_it_be(:group) { create(:group, :public) }
  let_it_be(:project) { create(:project, :public, namespace: group) }
  let_it_be(:user) { create(:user, name: 'Board Owner', maintainer_of: project) }

  let_it_be(:development) { create(:label, project: project, title: 'Development') }
  let_it_be(:bug) { create(:label, project: project, title: 'Bug') }
  let_it_be(:regression) { create(:label, project: project, title: 'Regression') }
  let_it_be(:stretch) { create(:label, project: project, title: 'Stretch') }

  let_it_be(:issue1) do
    create(:labeled_issue, project: project, title: 'Development issue', labels: [development],
      relative_position: 2)
  end

  let_it_be(:issue2) do
    create(:labeled_issue, project: project, title: 'Stretch goal issue', labels: [development, stretch],
      relative_position: 1)
  end

  let_it_be(:issue3) { create(:issue, project: project, title: 'Backlog issue') }

  let_it_be(:board) { create(:board, project: project) }
  let_it_be(:development_list) { create(:list, board: board, label: development, position: 0) }
  let_it_be(:bug_list) { create(:list, board: board, label: bug, position: 1) }

  base_output_path = 'graphql/boards/sidebar_integration/'

  before do
    allow_unlimited_graphql_complexity
  end

  def board_variables
    { fullPath: project.full_path, boardId: board.to_global_id.to_s, isGroup: false, isProject: true }
  end

  def post_recorded(path, variables, ee: false)
    post_graphql(get_graphql_query_as_string(path, ee: ee), current_user: user, variables: variables)
    expect_graphql_errors_to_be_empty

    json_response
  end

  # @note Recorded here because, when ids collide, the work items domain's responses would overwrite
  #   this board's card in the Apollo cache.
  def card_queries_by_iid
    {
      projectWorkItemAwardEmojis: 'work_items/graphql/award_emoji.query.graphql',
      workItemCurrentUserTodos: 'work_items/graphql/work_item_current_user_todos.query.graphql',
      workItemEmailParticipantsByIid: 'work_items/graphql/notes/work_item_email_participants_by_iid.query.graphql',
      workItemLinkedItems: 'work_items/graphql/work_item_linked_items.query.graphql',
      workItemLinkedResources: 'work_items/graphql/work_item_linked_resources.query.graphql',
      workItemNotesByIid: 'work_items/graphql/notes/work_item_notes_by_iid.query.graphql',
      workItemParticipants: 'work_items/graphql/work_item_participants.query.graphql',
      workItemTimeTracking: 'work_items/graphql/work_item_time_tracking.query.graphql',
      openChildItemCount: 'work_items/graphql/open_child_count.query.graphql'
    }
  end

  def card_queries_by_id
    {
      getAllowedWorkItemChildTypes: 'work_items/graphql/work_item_allowed_children.query.graphql',
      getAllowedWorkItemParentTypes: 'work_items/graphql/work_item_allowed_parent_types.query.graphql',
      getWorkItemDesignList: 'work_items/components/design_management/graphql/design_collection.query.graphql',
      getWorkItemNotificationsById: 'work_items/graphql/get_work_item_notifications_by_id.query.graphql',
      workItemDevelopment: 'work_items/graphql/work_item_development.query.graphql',
      workItemTreeQuery: 'work_items/graphql/work_item_tree.query.graphql'
    }
  end

  # @param issues [Array<Issue>] only the cards the specs open in the drawer, because each one costs 16 requests.
  def record_card_queries(issues)
    by_iid = card_queries_by_iid.transform_values do |path|
      issues.to_h do |issue|
        [issue.iid.to_s, post_recorded(path, { fullPath: project.full_path, iid: issue.iid.to_s })]
      end
    end
    by_id = card_queries_by_id.transform_values do |path|
      issues.to_h do |issue|
        id = WorkItem.find(issue.id).to_global_id.to_s
        [id, post_recorded(path, { id: id })]
      end
    end
    vulnerabilities = issues.to_h do |issue|
      [issue.iid.to_s, post_recorded('work_items/graphql/work_item_vulnerabilities.query.graphql',
        { fullPath: project.full_path, iid: issue.iid.to_s }, ee: true)]
    end

    by_iid.merge(by_id, workItemVulnerabilities: vulnerabilities)
  end

  # @note The project labels query runs last, because the example stores its response as its own fixture.
  def record_board(dir, card_issues:, requests: {})
    lists = board.lists.to_h do |list|
      [list.to_global_id.to_s, post_recorded('boards/graphql/lists_issues.query.graphql',
        board_variables.merge(id: list.to_global_id.to_s, first: 20))]
    end
    work_items = [issue1, issue2, issue3].to_h do |issue|
      [issue.iid.to_s, post_recorded('work_items/graphql/work_item_by_iid.query.graphql',
        { fullPath: project.full_path, iid: issue.iid.to_s })]
    end

    store_frontend_fixture(lists.to_json, "#{dir}lists_issues.json")
    store_frontend_fixture(work_items.to_json, "#{dir}namespace_work_item.json")
    store_frontend_fixture(record_card_queries(card_issues).to_json, "#{dir}card_queries.json")
    store_frontend_fixture(requests.to_json, "#{dir}requests.json")
    post_recorded('sidebar/components/labels/labels_select_widget/graphql/project_labels.query.graphql',
      { fullPath: project.full_path, searchTerm: '' })
  end

  # @return [Hash] the variables sent, which the handler matches to pick the recorded board.
  def update_labels(dir, issue, add: [], remove: [])
    variables = {
      input: {
        id: WorkItem.find(issue.id).to_global_id.to_s,
        labelsWidget: {
          addLabelIds: add.map { |label| label.to_global_id.to_s },
          removeLabelIds: remove.map { |label| label.to_global_id.to_s }
        }
      }
    }
    response = post_recorded('work_items/graphql/update_work_item.mutation.graphql', variables)
    expect(response.dig('data', 'workItemUpdate', 'errors')).to be_empty
    store_frontend_fixture(response.to_json, "#{dir}work_item_update.mutation.graphql.json")

    variables
  end

  it "#{base_output_path}project_board.query.graphql.json" do
    post_recorded('boards/graphql/project_board.query.graphql',
      { fullPath: project.full_path, boardId: board.to_global_id.to_s })

    expect(graphql_data_at(:namespace, :board, :id)).to eq(board.to_global_id.to_s)
  end

  it "#{base_output_path}board_lists.query.graphql.json" do
    post_recorded('boards/graphql/board_lists.query.graphql', board_variables, ee: true)

    expect(graphql_dig_at(graphql_data, :project, :board, :lists, :nodes).size).to eq(4)
  end

  it "#{base_output_path}initial/project_labels.query.graphql.json" do
    record_board("#{base_output_path}initial/", card_issues: [issue2, issue3])

    expect(graphql_data_at(:namespace, :labels, :nodes).size).to eq(4)
  end

  # Each directory holds the board as Rails returns it after one labels update from the drawer.
  {
    'add_bug' => [:issue2, [:bug], []],
    'add_bug_and_regression' => [:issue2, [:bug, :regression], []],
    'remove_stretch' => [:issue2, [], [:stretch]],
    'remove_development' => [:issue2, [], [:development]],
    'backlog_add_development' => [:issue3, [:development], []]
  }.each do |name, (issue_name, add_names, remove_names)|
    it "#{base_output_path}#{name}/project_labels.query.graphql.json" do
      dir = "#{base_output_path}#{name}/"
      issue = public_send(issue_name)
      add = add_names.map { |label_name| public_send(label_name) }
      remove = remove_names.map { |label_name| public_send(label_name) }
      expected_labels = issue.reload.labels.to_a + add - remove

      record_board(dir, card_issues: [issue],
        requests: { workItemUpdate: update_labels(dir, issue, add: add, remove: remove) })

      expect(issue.reload.labels).to match_array(expected_labels)
    end
  end

  it "#{base_output_path}create_label/project_labels.query.graphql.json" do
    dir = "#{base_output_path}create_label/"
    create_variables = { title: 'test label', color: '#cc338b', projectPath: project.full_path }
    created = post_recorded(
      'sidebar/components/labels/labels_select_widget/graphql/create_label.mutation.graphql', create_variables
    )
    store_frontend_fixture(created.to_json, "#{dir}create_label.mutation.graphql.json")
    update_variables = update_labels(dir, issue2, add: [Label.find_by!(title: 'test label')])

    record_board(dir, card_issues: [issue2],
      requests: { createLabel: create_variables, workItemUpdate: update_variables })

    expect(issue2.reload.labels.map(&:title)).to include('test label')
  end
end
