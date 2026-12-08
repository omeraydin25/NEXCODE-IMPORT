# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Boards filters Integration (GraphQL fixtures)', type: :request, feature_category: :planning_views do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers
  include_context 'with unique board fixture ids'

  let_it_be(:group, freeze: false) { create(:group, :public) }
  let_it_be(:project, freeze: false) { create(:project, :public, namespace: group) }
  let_it_be(:project_board) { create(:board, project: project) }
  let_it_be(:group_board) { create(:board, group: group) }
  let_it_be(:user, freeze: false) do
    create(:user, name: 'Filter User', username: 'filter-user', maintainer_of: project, owner_of: group)
  end

  let_it_be(:child_project_member) do
    create(:user, name: 'Child Project Member', username: 'child-project-member', maintainer_of: project)
  end

  let_it_be(:label, freeze: false) { create(:label, project: project, title: 'Label') }
  let_it_be(:label_with_space) { create(:label, project: project, title: 'Two words') }
  let_it_be(:milestone_1, freeze: false) do
    create(:milestone, project: project, title: 'Milestone 1', due_date: 3.days.from_now)
  end

  let_it_be(:milestone_2, freeze: false) do
    create(:milestone, project: project, title: 'Milestone 2', due_date: Date.tomorrow)
  end

  # Distinct dates, because the releases endpoint sorts by released_at and a tie has no fixed order.
  let_it_be(:release) do
    create(:release, tag: 'v1.0', project: project, milestones: [milestone_1], released_at: 2.days.ago)
  end

  let_it_be(:release_2) do
    create(:release, tag: 'v2.0', project: project, milestones: [milestone_2], released_at: 1.day.ago)
  end

  let_it_be(:epic, freeze: false) { create(:epic, group: group, title: 'Filter epic') }
  let_it_be(:cadence_1, freeze: false) { create(:iterations_cadence, group: group, title: 'Cadence 1') }
  let_it_be(:cadence_2, freeze: false) { create(:iterations_cadence, group: group, title: 'Cadence 2') }
  let_it_be(:iteration, freeze: false) do
    create(:iteration, :with_title, title: 'Current sprint', iterations_cadence: cadence_1,
      start_date: Time.zone.today)
  end

  let_it_be(:iteration_2, freeze: false) { create(:iteration, iterations_cadence: cadence_2) }
  let_it_be(:iteration_3) { create(:iteration, iterations_cadence: cadence_1) }

  let_it_be(:authored_issue, freeze: false) do
    create(:issue, project: project, title: 'Authored issue', author: user, milestone: milestone_1, weight: 2,
      health_status: :on_track)
  end

  let_it_be(:assigned_issue) do
    create(:labeled_issue, project: project, title: 'Assigned issue', assignees: [user],
      labels: [label, label_with_space], milestone: milestone_2, confidential: true, iteration: iteration, weight: 3)
  end

  let_it_be(:other_iteration_issue) do
    create(:issue, project: project, title: 'Other iteration issue', iteration: iteration_2)
  end

  let_it_be(:incident) { create(:incident, project: project, title: 'Incident issue') }
  let_it_be(:ticket) do
    create(:issue, :ticket, project: project, title: 'Ticket issue', author: create(:support_bot),
      external_author: 'user@example.com')
  end

  let_it_be(:award_emoji) { create(:award_emoji, name: AwardEmoji::THUMBS_UP, user: user, awardable: authored_issue) }
  let_it_be(:epic_issue) { create(:epic_issue, epic: epic, issue: authored_issue, relative_position: 1) }

  before_all do
    create(:labeled_issue, project: project, title: 'At risk issue', labels: [label_with_space],
      health_status: :at_risk)
  end

  before do
    stub_licensed_features(epics: true, iterations: true, issuable_health_status: true, issue_weights: true)
  end

  base_output_path = 'graphql/boards/filters_integration/'

  def board_query(type)
    get_graphql_query_as_string("boards/graphql/#{type}_board.query.graphql")
  end

  def board_variables(type)
    namespace, board = type == :project ? [project, project_board] : [group, group_board]

    {
      fullPath: namespace.full_path, boardId: board.to_global_id.to_s,
      isGroup: type == :group, isProject: type == :project
    }
  end

  def list_of(type, list_type)
    board = type == :project ? project_board : group_board
    board.lists.find_by!(list_type: list_type)
  end

  def record_list_issues(type, list_type: :backlog, filters: {})
    query = get_graphql_query_as_string('boards/graphql/lists_issues.query.graphql')

    post_graphql(query, current_user: user,
      variables: board_variables(type).merge(id: list_of(type, list_type).to_global_id.to_s, filters: filters,
        first: 10))

    expect_graphql_errors_to_be_empty
  end

  def type_gid(issue)
    "gid://gitlab/WorkItems::Type/#{issue.work_item_type_id}"
  end

  # @param name [Symbol] the fixture name
  # @return [Hash] the `filters` variable the board sends for that filter
  # @note The board always sends `not`, so every entry starts from an empty one.
  def filters_for(name)
    {
      epic: { epicId: epic.to_global_id.to_s },
      iteration: { iterationId: iteration.to_global_id.to_s },
      iteration_current: { iterationWildcardId: 'CURRENT' },
      not_iteration: { not: { iterationId: iteration.to_global_id.to_s } },
      not_iteration_current: { not: { iterationWildcardId: 'CURRENT' } },
      weight: { weight: '2' },
      health_on_track: { healthStatusFilter: 'onTrack' },
      health_none: { healthStatusFilter: 'NONE' },
      health_any_not_on_track: { healthStatusFilter: 'ANY', not: { healthStatusFilter: 'onTrack' } },
      combined_on_track: {
        healthStatusFilter: 'onTrack', weight: '2', epicId: epic.to_global_id.to_s, search: 'Authored'
      },
      combined_none: {
        healthStatusFilter: 'NONE', not: { weight: '2' }, epicWildcardId: 'NONE',
        iterationId: iteration.to_global_id.to_s, search: 'Assigned'
      },
      author: { authorUsername: user.username },
      assignee: { assigneeUsername: user.username },
      label: { labelName: [label.title] },
      label_with_space: { labelName: [label_with_space.title] },
      two_labels: { labelName: [label.title, label_with_space.title] },
      release: { releaseTag: release.tag },
      confidential: { confidential: true },
      milestone: { milestoneTitle: milestone_1.title },
      reaction: { myReactionEmoji: AwardEmoji::THUMBS_UP },
      type_incident: { workItemTypeIds: [type_gid(incident)] },
      type_ticket: { workItemTypeIds: [type_gid(ticket)] }
    }.fetch(name).reverse_merge(not: {})
  end

  def recorded_issue_titles(type)
    graphql_dig_at(graphql_data, type, :board, :lists, :nodes, 0, :issues, :nodes).pluck('title')
  end

  board_types = %i[project group]
  licensed_filters = %i[
    epic iteration iteration_current not_iteration not_iteration_current weight health_on_track health_none
    health_any_not_on_track combined_on_track combined_none
  ]
  core_filters = %i[
    author assignee label label_with_space two_labels release confidential milestone reaction type_incident
    type_ticket
  ]

  describe GraphQL::Query, 'filtered backlog' do
    licensed_filters.each do |name|
      board_types.each do |type|
        it "#{base_output_path}lists_issues_#{type}_#{name}.query.graphql.json" do
          # Fixtures record under a frozen date, while `let_it_be` records ran on the real date.
          # Move the sprint onto the frozen date so it is the current iteration.
          if name.end_with?('current')
            iteration.update_columns(start_date: Time.zone.today, due_date: Time.zone.tomorrow)
          end

          record_list_issues(type, filters: filters_for(name))

          expect(recorded_issue_titles(type)).not_to be_empty
        end
      end
    end

    core_filters.each do |name|
      it "#{base_output_path}lists_issues_project_#{name}.query.graphql.json" do
        record_list_issues(:project, filters: filters_for(name))

        expect(recorded_issue_titles(:project)).not_to be_empty
      end
    end

    context 'when an issue moves out of the filtered milestone' do
      def create_moved_issue
        create(:issue, project: project, title: 'Moved issue', milestone: milestone_1)
      end

      it "#{base_output_path}lists_issues_project_milestone_with_moved_issue.query.graphql.json" do
        create_moved_issue

        record_list_issues(:project, filters: filters_for(:milestone))

        expect(recorded_issue_titles(:project)).to include('Moved issue')
      end

      it "#{base_output_path}lists_issues_project_milestone_after_move.query.graphql.json" do
        create_moved_issue.update!(milestone: milestone_2)

        record_list_issues(:project, filters: filters_for(:milestone))

        expect(recorded_issue_titles(:project)).not_to include('Moved issue')
      end
    end
  end

  # The handler matches a request against these to pick its recorded backlog.
  describe 'filtered backlog filters' do
    filter_names = licensed_filters + core_filters

    # The fixture helper stores `response` after the example.
    define_method(:response) { filter_names.index_with { |name| filters_for(name) }.to_json }

    it "#{base_output_path}filtered_backlogs.json" do
      expect(response).to be_present
    end
  end

  board_types.each do |type|
    describe GraphQL::Query, "#{type} board" do
      it "#{base_output_path}#{type}_board.query.graphql.json" do
        post_graphql(board_query(type), current_user: user, variables: board_variables(type))

        expect_graphql_errors_to_be_empty
      end

      it "#{base_output_path}list_issues_#{type}.query.graphql.json" do
        query = get_graphql_query_as_string('boards/graphql/board_lists.query.graphql', ee: true)

        post_graphql(query, current_user: user, variables: board_variables(type))

        expect_graphql_errors_to_be_empty
      end

      it "#{base_output_path}lists_issues_#{type}_backlog.query.graphql.json" do
        record_list_issues(type)

        expect(recorded_issue_titles(type).size).to eq(6)
      end

      it "#{base_output_path}lists_issues_#{type}_closed.query.graphql.json" do
        record_list_issues(type, list_type: :closed)

        expect(recorded_issue_titles(type)).to be_empty
      end

      it "#{base_output_path}users_autocomplete_#{type}.query.graphql.json" do
        query = get_graphql_query_as_string('graphql_shared/queries/users_autocomplete.query.graphql')

        post_graphql(query, current_user: user,
          variables: { fullPath: board_variables(type)[:fullPath], search: '', isProject: type == :project })

        expect_graphql_errors_to_be_empty
      end

      it "#{base_output_path}board_labels_#{type}.query.graphql.json" do
        post_graphql(get_graphql_query_as_string('boards/graphql/board_labels.query.graphql'), current_user: user,
          variables: board_variables(type).except(:boardId).merge(searchTerm: ''))

        expect_graphql_errors_to_be_empty
      end

      it "#{base_output_path}search_milestones_#{type}.query.graphql.json" do
        query = get_graphql_query_as_string(
          'vue_shared/components/filtered_search_bar/queries/search_milestones.query.graphql')

        post_graphql(query, current_user: user,
          variables: { fullPath: board_variables(type)[:fullPath], search: '', isProject: type == :project })

        expect_graphql_errors_to_be_empty
      end

      it "#{base_output_path}search_iterations_#{type}.query.graphql.json" do
        query = get_graphql_query_as_string('work_items/list/graphql/search_iterations.query.graphql', ee: true)

        post_graphql(query, current_user: user,
          variables: { fullPath: board_variables(type)[:fullPath], search: '', isProject: type == :project })

        expect_graphql_errors_to_be_empty
      end
    end
  end

  # The Epic token always searches the group, from a project board too.
  it "#{base_output_path}search_epics_group.query.graphql.json" do
    query = get_graphql_query_as_string(
      'vue_shared/components/filtered_search_bar/queries/search_epics.query.graphql', ee: true)

    post_graphql(query, current_user: user, variables: { fullPath: group.full_path, search: '' })

    expect_graphql_errors_to_be_empty
  end

  describe 'REST endpoints' do
    before do
      sign_in(user)
    end

    it "#{base_output_path}project_releases.json" do
      get project_releases_path(project, format: :json)

      expect(response).to be_successful
    end

    it "#{base_output_path}group_releases.json" do
      get group_releases_path(group, format: :json)

      expect(response).to be_successful
    end

    it "#{base_output_path}award_emojis.json" do
      get autocomplete_award_emojis_path

      expect(response).to be_successful
    end
  end
end
