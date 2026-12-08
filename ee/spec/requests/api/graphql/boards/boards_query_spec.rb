# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'get list of boards', feature_category: :planning_views do
  include GraphqlHelpers

  include_context 'group and project boards query context'

  let_it_be(:parent_group) { create(:group) }
  let_it_be(:label) { create(:group_label, group: parent_group) }

  before do
    stub_licensed_features(multiple_group_issue_boards: true, epics: true)
  end

  shared_examples 'a board epics query' do
    before do
      parent_group.add_developer(current_user)
    end

    def board_epic_query(board)
      epic_query = <<~EPIC
        epics(issueFilters: {labelName: "#{label.title}", not: {authorUsername: "#{current_user.username}"}}) {
          nodes {
            id
            title
            userPreferences {
              collapsed
            }
          }
        }
      EPIC

      graphql_query_for(
        board_parent_type,
        { 'fullPath' => board_parent.full_path },
        query_graphql_field(
          'board', { id: global_id_of(board) },
          epic_query
        )
      )
    end

    def board_milestone_query(board)
      graphql_query_for(
        board_parent_type,
        { 'fullPath' => board_parent.full_path },
        query_graphql_field(
          'board', { id: global_id_of(board) },
          'milestone { id }'
        )
      )
    end

    context 'when board is scoped to a wildcard milestone' do
      it 'returns milestone global ID in the correct format' do
        board = create(:board, resource_parent: board_parent, milestone_id: -3)

        post_graphql(board_milestone_query(board), current_user: current_user)

        expect(graphql_data.dig(board_parent_type, "board", "milestone", "id")).to eq("gid://gitlab/Milestone/-3")
      end
    end

    it 'returns open epics referenced by issues in the board' do
      board = create(:board, resource_parent: board_parent)
      issue_project = board_parent.is_a?(Project) ? board_parent : create(:project, group: board_parent)
      # matches filters:
      issue1 = create(:issue, project: issue_project, labels: [label])
      # matches filters, but is assigned to the same epic as issue1:
      issue2 = create(:issue, project: issue_project, labels: [label])
      # doesn't match labelName filter:
      issue3 = create(:issue, project: issue_project)
      # matches filters, but its epic is closed:
      issue4 = create(:issue, project: issue_project, labels: [label])
      # doesn't match negated authorUsername filter:
      issue5 = create(:issue, project: issue_project, labels: [label], author: current_user)

      epic1 = create(:epic, group: parent_group)
      epic2 = create(:epic, group: parent_group)
      epic3 = create(:epic, :closed, group: parent_group)

      create(:epic_issue, issue: issue1, epic: epic1)
      create(:epic_issue, issue: issue2, epic: epic1)
      create(:epic_issue, issue: issue3, epic: epic2)
      create(:epic_issue, issue: issue4, epic: epic3)
      create(:epic_issue, issue: issue5, epic: epic2)

      create(:epic_user_preference, board: board, epic: epic1, user: current_user, collapsed: true)

      post_graphql(board_epic_query(board), current_user: current_user)

      aggregate_failures 'board epics response' do
        epics = board_data['epics']['nodes']

        expect(epics.size).to eq(1)
        expect(epics.first['title']).to eq(epic1.title)
        expect(epics.first['userPreferences']['collapsed']).to be(true)
      end
    end
  end

  describe 'for a project' do
    let_it_be(:board_parent) { create(:project, group: parent_group) }

    it_behaves_like 'a board epics query'
  end

  describe 'for a group' do
    let_it_be(:board_parent) { create(:group, :private, parent: parent_group) }

    it_behaves_like 'group and project boards query'
    it_behaves_like 'a board epics query'

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_issue_board, :read_epic] do
      let_it_be(:board) { create(:board, resource_parent: board_parent) }
      let_it_be(:issue_project) { create(:project, group: board_parent) }
      let_it_be(:epic) { create(:epic, group: board_parent) }
      let_it_be(:epic_issue) { create(:epic_issue, issue: create(:issue, project: issue_project), epic: epic) }
      let_it_be(:user) { create(:user, developer_of: board_parent) }
      let_it_be(:preference) { create(:epic_user_preference, user: user, board: board, epic: epic, collapsed: true) }

      let(:boundary_object) { board_parent }
      let(:query) do
        graphql_query_for(:group, { full_path: board_parent.full_path },
          query_graphql_field(:boards, { first: 1 },
            'nodes { epics(first: 1) { nodes { userPreferences { collapsed } } } }'))
      end

      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
      let(:skipped_data_path) { [:group, :boards, :nodes, 0, :epics, :nodes, 0, :user_preferences] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_group, :read_issue_board, :read_epic] do
      let_it_be(:board) { create(:board, resource_parent: board_parent) }
      let_it_be(:issue_project) { create(:project, group: board_parent) }
      let_it_be(:issue) { create(:issue, project: issue_project) }
      let_it_be(:epic) { create(:epic, group: board_parent) }
      let_it_be(:epic_issue) { create(:epic_issue, issue: issue, epic: epic) }

      let(:user) { create(:user, developer_of: board_parent) }
      let(:boundary_object) { board_parent }
      let(:query) do
        graphql_query_for(:group, { full_path: board_parent.full_path },
          query_graphql_field(:boards, {}, 'nodes { epics { nodes { id } } }'))
      end

      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    describe 'aggregate types of a board epic that skip granular token authorization' do
      let_it_be(:board) { create(:board, resource_parent: board_parent) }
      let_it_be(:issue_project) { create(:project, group: board_parent) }
      let_it_be(:issue) { create(:issue, project: issue_project) }
      let_it_be(:epic) { create(:epic, group: board_parent) }
      let_it_be(:epic_issue) { create(:epic_issue, issue: issue, epic: epic) }

      let(:user) { create(:user, developer_of: board_parent) }
      let(:boundary_object) { board_parent }
      let(:query) do
        graphql_query_for(:group, { full_path: board_parent.full_path },
          query_graphql_field(:boards, { first: 1 }, "nodes { epics(first: 1) { nodes { #{board_epic_fields} } } }"))
      end

      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

      context 'when loading the descendant counts' do
        let(:board_epic_fields) { 'descendantCounts { openedEpics openedIssues }' }

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_group, :read_issue_board, :read_epic] do
          let(:skipped_data_path) { [:group, :boards, :nodes, 0, :epics, :nodes, 0, :descendant_counts] }
        end
      end

      context 'when loading the descendant weights' do
        let(:board_epic_fields) { 'descendantWeightSum { openedIssuesTotal closedIssuesTotal }' }

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_group, :read_issue_board, :read_epic] do
          let(:skipped_data_path) { [:group, :boards, :nodes, 0, :epics, :nodes, 0, :descendant_weight_sum] }
        end
      end

      context 'when loading the health status' do
        let(:board_epic_fields) { 'healthStatus { issuesAtRisk issuesOnTrack }' }

        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          [:read_group, :read_issue_board, :read_epic] do
          let(:skipped_data_path) { [:group, :boards, :nodes, 0, :epics, :nodes, 0, :health_status] }
        end
      end
    end
  end
end
