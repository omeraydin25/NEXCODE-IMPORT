# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying the issues of a board list', feature_category: :planning_views do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:board) { create(:board, resource_parent: project) }
  let_it_be(:label) { create(:label, project: project) }
  let_it_be(:list) { create(:list, board: board, label: label) }
  let_it_be(:cadence) { create(:iterations_cadence, group: group) }

  let(:query) { get_graphql_query_as_string('boards/graphql/lists_issues.query.graphql') }
  let(:variables) do
    {
      fullPath: project.full_path, boardId: board.to_global_id.to_s, id: list.to_global_id.to_s,
      isProject: true, first: 20
    }
  end

  before_all do
    group.add_reporter(user)
  end

  before do
    stub_licensed_features(epics: true, iterations: true, issue_weights: true, blocked_issues: true,
      issuable_health_status: true, work_item_status: true)
  end

  def create_board_issue(index, issue_project: project, list_label: label)
    start_date = Date.current + (index * 10).days

    issue = create(:issue,
      project: issue_project,
      author: create(:user),
      assignees: [create(:user)],
      labels: [list_label, create(:label, project: issue_project)],
      milestone: create(:milestone, project: issue_project),
      iteration: create(:iteration, iterations_cadence: cadence, start_date: start_date, due_date: start_date + 5.days),
      epic: create(:epic, group: group),
      weight: 2,
      health_status: :on_track)
    create(:issue_link, source: create(:issue, project: issue_project), target: issue, link_type: 'blocks')
  end

  def post_query
    post_graphql(query, current_user: user, variables: variables)
  end

  def issue_nodes
    graphql_dig_at(graphql_data, :project, :board, :lists, :nodes, 0, :issues, :nodes)
  end

  it 'does not run more queries for each issue on the list' do
    create_board_issue(0)
    post_query

    control = ActiveRecord::QueryRecorder.new { post_query }
    expect(issue_nodes.size).to eq(1)

    (1..3).each { |index| create_board_issue(index) }

    expect { post_query }.not_to exceed_query_limit(control)
    expect_graphql_errors_to_be_empty
    expect(issue_nodes.size).to eq(4)
  end

  context 'on a group board with issues from several projects' do
    let_it_be(:group_label) { create(:group_label, group: group) }
    let_it_be(:group_board) { create(:board, resource_parent: group) }
    let_it_be(:group_list) { create(:list, board: group_board, label: group_label) }

    let(:variables) do
      {
        fullPath: group.full_path, boardId: group_board.to_global_id.to_s, id: group_list.to_global_id.to_s,
        isGroup: true, first: 20
      }
    end

    def post_query
      post_graphql(query, variables: variables)
    end

    def issue_nodes
      graphql_dig_at(graphql_data, :group, :board, :lists, :nodes, 0, :issues, :nodes)
    end

    def create_issue_in_new_project(index)
      create_board_issue(index, issue_project: create(:project, :private, group: group), list_label: group_label)
    end

    # Sign in with a session, like the board UI. Token requests also check each issue's project boundary.
    before do
      sign_in(user)
    end

    it 'does not run more queries for each project on the list' do
      # Two projects, so the control runs the same cross-project batch preloads.
      (0..1).each { |index| create_issue_in_new_project(index) }
      post_query

      control = ActiveRecord::QueryRecorder.new { post_query }
      expect(issue_nodes.size).to eq(2)

      (2..4).each { |index| create_issue_in_new_project(index) }

      # The labels load the same projects again with their IDs in another order, which misses the query cache.
      expect { post_query }.not_to exceed_query_limit(control).with_threshold(1)
      expect_graphql_errors_to_be_empty
      expect(issue_nodes.size).to eq(5)
    end

    it 'does not load project settings when the email fields are not selected' do
      create_issue_in_new_project(0)
      id_only_query = <<~GQL
        query($fullPath: ID!, $boardId: BoardID!, $id: ListID) {
          group(fullPath: $fullPath) { board(id: $boardId) { lists(id: $id) { nodes {
            issues(first: 20) { nodes { id } } } } } }
        }
      GQL

      recorder = ActiveRecord::QueryRecorder.new { post_graphql(id_only_query, variables: variables) }

      expect_graphql_errors_to_be_empty
      expect(recorder.log.grep(/FROM "project_settings"/)).to be_empty
    end
  end
end
