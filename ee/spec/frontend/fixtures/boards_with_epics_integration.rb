# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Epic boards Integration (GraphQL fixtures)', type: :request, feature_category: :planning_views do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include_context 'with unique board fixture ids'

  let_it_be(:group) { create(:group, :public, path: 'epic-boards') }
  let_it_be(:user) { create(:user, maintainer_of: group) }
  let_it_be(:epic_board) { create(:epic_board, group: group, name: 'Epic board 1') }
  let_it_be(:epic_board_2) { create(:epic_board, group: group, name: 'Epic board 2') }

  base_output_path = 'graphql/boards/epic_integration/'

  before do
    stub_licensed_features(epics: true)
  end

  def query(file)
    get_graphql_query_as_string("boards/graphql/#{file}", ee: true)
  end

  def board_variables(board)
    { fullPath: group.full_path, boardId: board.to_global_id.to_s }
  end

  def record(file, operation, variables)
    post_graphql(query(operation), current_user: user, variables: variables)
    expect_graphql_errors_to_be_empty
    store_frontend_fixture(json_response.to_json, file)
  end

  it "#{base_output_path}epic_boards.query.graphql.json" do
    post_graphql(query('epic_boards.query.graphql'), current_user: user, variables: { fullPath: group.full_path })

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :group, :boards, :nodes, :name))
      .to contain_exactly('Epic board 1', 'Epic board 2')
  end

  it "#{base_output_path}epic_board.query.graphql.json" do
    post_graphql(query('epic_board.query.graphql'), current_user: user, variables: board_variables(epic_board))

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('Epic board 1')
  end

  it "#{base_output_path}epic_board_2.query.graphql.json" do
    post_graphql(query('epic_board.query.graphql'), current_user: user, variables: board_variables(epic_board_2))

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('Epic board 2')
  end

  # The seeded boards have no lists, so only the created board records list queries.
  it "#{base_output_path}board_list_epics.query.graphql.json" do
    post_graphql(query('epic_board_lists.query.graphql'), current_user: user, variables: board_variables(epic_board))

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes)).to be_empty
  end

  it "#{base_output_path}board_list_epics_2.query.graphql.json" do
    post_graphql(query('epic_board_lists.query.graphql'), current_user: user,
      variables: board_variables(epic_board_2))

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes)).to be_empty
  end

  # The app switches to the created board, so its metadata and default lists are recorded with it.
  it "#{base_output_path}epic_board_created.query.graphql.json" do
    record("#{base_output_path}create_epic_board.mutation.graphql.json", 'epic_board_create.mutation.graphql',
      { input: { name: 'This is a new board', groupPath: group.full_path } })
    created = Boards::EpicBoard.find_by!(name: 'This is a new board')
    expect(graphql_dig_at(graphql_data, :epicBoardCreate, :epicBoard, :id)).to eq(created.to_global_id.to_s)

    record("#{base_output_path}board_list_epics_created.query.graphql.json", 'epic_board_lists.query.graphql',
      board_variables(created))
    expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, :listType)).to eq(%w[backlog closed])

    created.lists.each do |list|
      record("#{base_output_path}epic_board_list_epics_with_color_#{list.list_type}.query.graphql.json",
        'lists_epics_with_color.query.graphql', { **board_variables(created), id: list.to_global_id.to_s })
      expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, 0, :epics, :nodes)).to be_empty

      record("#{base_output_path}epic_board_list_ee_#{list.list_type}.query.graphql.json",
        'epic_board_lists_deferred.query.graphql', { id: list.to_global_id.to_s })
    end

    post_graphql(query('epic_board.query.graphql'), current_user: user, variables: board_variables(created))

    expect_graphql_errors_to_be_empty
    expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('This is a new board')
  end

  it "#{base_output_path}destroy_epic_board.mutation.graphql.json" do
    post_graphql(query('epic_board_destroy.mutation.graphql'), current_user: user,
      variables: { id: epic_board.to_global_id.to_s })

    expect_graphql_errors_to_be_empty
    expect(Boards::EpicBoard.exists?(epic_board.id)).to be(false)
  end

  describe GraphQL::Query, 'new epic' do
    let_it_be(:new_epic_group) { create(:group, :public, path: 'epic-board-new-epic') }
    let_it_be(:new_epic_board) { create(:epic_board, group: new_epic_group, name: 'New epic board') }
    let_it_be(:label) { create(:group_label, group: new_epic_group, title: 'Label1') }
    let_it_be(:label_list) { create(:epic_list, epic_board: new_epic_board, label: label, position: 0) }
    let_it_be(:backlog_list) { create(:epic_list, epic_board: new_epic_board, list_type: :backlog, label: nil) }
    let_it_be(:closed_list) { create(:epic_list, epic_board: new_epic_board, list_type: :closed, label: nil) }

    new_epic_path = "#{base_output_path}new_epic/"

    before_all do
      new_epic_group.add_maintainer(user)
    end

    def new_epic_board_variables
      { fullPath: new_epic_group.full_path, boardId: new_epic_board.to_global_id.to_s }
    end

    it "#{new_epic_path}epic_board.query.graphql.json" do
      post_graphql(query('epic_board.query.graphql'), current_user: user, variables: new_epic_board_variables)

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :namespace, :board, :name)).to eq('New epic board')
    end

    it "#{new_epic_path}board_list_epics.query.graphql.json" do
      post_graphql(query('epic_board_lists.query.graphql'), current_user: user, variables: new_epic_board_variables)

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, :title)).to eq(%w[Open Label1 Closed])
    end

    %i[backlog_list label_list closed_list].each do |list_name|
      it "#{new_epic_path}epic_board_list_epics_with_color_#{list_name}.query.graphql.json" do
        list = public_send(list_name)
        post_graphql(query('lists_epics_with_color.query.graphql'), current_user: user,
          variables: { **new_epic_board_variables, id: list.to_global_id.to_s })

        expect_graphql_errors_to_be_empty
        expect(graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, 0, :epics, :nodes)).to be_empty
      end

      it "#{new_epic_path}epic_board_list_ee_#{list_name}.query.graphql.json" do
        post_graphql(query('epic_board_lists_deferred.query.graphql'), current_user: user,
          variables: { id: public_send(list_name).to_global_id.to_s })

        expect_graphql_errors_to_be_empty
        expect(graphql_dig_at(graphql_data, :epicBoardList, :metadata, :epicsCount)).to eq(0)
      end
    end

    it "#{new_epic_path}get_sub_groups.query.graphql.json" do
      post_graphql(get_graphql_query_as_string('boards/graphql/sub_groups.query.graphql'), current_user: user,
        variables: { fullPath: new_epic_group.full_path, search: '' })

      expect_graphql_errors_to_be_empty
      expect(graphql_dig_at(graphql_data, :group, :fullPath)).to eq('epic-board-new-epic')
    end

    # The board opens the created epic in the work item drawer, so the drawer's queries are recorded
    # for it too. Each value is the query path and the variables the drawer sends besides `fullPath`.
    drawer_namespace_queries = {
      'work_item_metadata' => ['work_items/graphql/work_item_metadata.query.graphql', {}, true],
      'workspace_permissions' => ['work_items/graphql/workspace_permissions.query.graphql', {}],
      'group_workspace_permissions' => ['work_items/graphql/group_workspace_permissions.query.graphql', {}],
      'namespace_work_item_types' => ['work_items/graphql/namespace_work_item_types.query.graphql', {}],
      'project_generate_description_permissions' =>
        ['work_items/graphql/ai_permissions_for_project.query.graphql', {}],
      'namespace_merge_requests_enabled' =>
        ['work_items/graphql/namespace_merge_requests_enabled.query.graphql', {}],
      'work_item_types_configuration' =>
        ['work_items/graphql/work_item_types_configuration.query.graphql', { includeFilterableFlags: true }]
    }

    drawer_iid_queries = {
      'namespace_work_item' => ['work_items/graphql/work_item_by_iid.query.graphql', {}],
      'work_item_notes_by_iid' =>
        ['work_items/graphql/notes/work_item_notes_by_iid.query.graphql', { pageSize: 15, sort: 'CREATED_ASC' }],
      'work_item_linked_items' => ['work_items/graphql/work_item_linked_items.query.graphql', {}],
      'work_item_current_user_todos' => ['work_items/graphql/work_item_current_user_todos.query.graphql', {}],
      'work_item_linked_resources' => ['work_items/graphql/work_item_linked_resources.query.graphql', {}],
      'project_work_item_award_emojis' => ['work_items/graphql/award_emoji.query.graphql', { pageSize: 100 }],
      'work_item_participants' => ['work_items/graphql/work_item_participants.query.graphql', {}],
      'work_item_time_tracking' => ['work_items/graphql/work_item_time_tracking.query.graphql', {}],
      'work_item_crm_contacts' => ['work_items/graphql/work_item_crm_contacts.query.graphql', {}],
      'work_item_email_participants_by_iid' =>
        ['work_items/graphql/notes/work_item_email_participants_by_iid.query.graphql', {}],
      'work_item_vulnerabilities' =>
        ['work_items/graphql/work_item_vulnerabilities.query.graphql', { first: 25, after: '' }, true]
    }

    drawer_id_queries = {
      'get_allowed_work_item_child_types' => ['work_items/graphql/work_item_allowed_children.query.graphql', {}],
      'get_allowed_work_item_parent_types' =>
        ['work_items/graphql/work_item_allowed_parent_types.query.graphql', {}],
      'work_item_tree_query' => ['work_items/graphql/work_item_tree.query.graphql', { pageSize: 50, endCursor: '' }],
      'get_work_item_design_list' =>
        ['work_items/components/design_management/graphql/design_collection.query.graphql', { atVersion: nil }],
      'work_item_development' => ['work_items/graphql/work_item_development.query.graphql', {}],
      'get_work_item_notifications_by_id' =>
        ['work_items/graphql/get_work_item_notifications_by_id.query.graphql', {}]
    }

    # The drawer queries need the epic the mutation creates, so they are recorded in its example.
    it "#{new_epic_path}drawer/namespace_paths.query.graphql.json" do
      allow_unlimited_graphql_complexity
      record("#{new_epic_path}create_epic.mutation.graphql.json", 'epic_create.mutation.graphql',
        { input: { title: 'epic bug', groupPath: new_epic_group.full_path, addLabelIds: [label.id] } })
      epic = new_epic_group.epics.find_by!(title: 'epic bug')
      expect(epic.labels).to contain_exactly(label)

      record_drawer_query = ->(name, (path, extra, ee), base) do
        post_graphql(get_graphql_query_as_string(path, ee: ee || false), current_user: user,
          variables: base.merge(extra))
        expect_graphql_errors_to_be_empty
        store_frontend_fixture(json_response.to_json, "#{new_epic_path}drawer/#{name}.query.graphql.json")
        json_response
      end

      iid_responses = drawer_iid_queries.to_h do |name, query_args|
        [name, record_drawer_query.call(name, query_args, { fullPath: new_epic_group.full_path, iid: epic.iid.to_s })]
      end
      drawer_id_queries.each do |name, query_args|
        record_drawer_query.call(name, query_args, { id: WorkItem.find(epic.issue_id).to_global_id.to_s })
      end
      drawer_namespace_queries.each do |name, query_args|
        record_drawer_query.call(name, query_args, { fullPath: new_epic_group.full_path })
      end

      work_item = iid_responses['namespace_work_item'].dig('data', 'namespace', 'workItem')
      expect(work_item).to include('title' => 'epic bug', 'iid' => epic.iid.to_s)

      post_graphql(get_graphql_query_as_string('work_items/graphql/namespace_paths.query.graphql'),
        current_user: user, variables: {
          fullPath: new_epic_group.full_path, iidForAutocompleteSources: epic.iid.to_s,
          iidForMarkdownPreview: epic.iid.to_s, workItemTypeId: work_item.dig('workItemType', 'id')
        })

      expect_graphql_errors_to_be_empty
    end
  end
end
