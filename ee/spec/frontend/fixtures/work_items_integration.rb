# frozen_string_literal: true

require 'spec_helper'

# rubocop:disable RSpec/MultipleMemoizedHelpers -- a fixture generator's seed is inherently many records
RSpec.describe 'Work Items Integration (GraphQL fixtures)', type: :request, feature_category: :team_planning do
  include ApiHelpers
  include GraphqlHelpers
  include JavaScriptFixturesHelpers

  let_it_be(:user, freeze: false) { create(:user) }
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:project, freeze: false) { create(:project, :repository, group: group) }
  let_it_be(:label1, freeze: false) { create(:label, project: project, title: 'To Do', color: '#F0AD4E') }
  let_it_be(:label2, freeze: false) { create(:label, project: project, title: 'Doing', color: '#5CB85C') }
  let_it_be(:assignable_user, freeze: false) { create(:user, username: 'assignable_user', name: 'Assignable User') }
  # A public project readable without authentication. The metadata query run with no
  # current_user against it returns every namespace permission false and
  # showNewWorkItem false, backing the NO_PERMISSIONS variant used by the
  # anonymous-user list spec.
  let_it_be(:public_project, freeze: false) { create(:project, :public, :repository, group: group) }
  let_it_be(:non_member, freeze: false) { create(:user) }

  let_it_be(:second_assignable_user, freeze: false) do
    create(:user, username: 'second_assignable_user', name: 'Second Assignable User')
  end

  let_it_be(:milestone, freeze: false) do
    create(:milestone, project: project, title: 'v1.0', start_date: 30.days.ago, due_date: 30.days.from_now)
  end

  let_it_be(:second_milestone, freeze: false) do
    create(:milestone, project: project, title: 'v2.0', start_date: 30.days.from_now,
      due_date: 60.days.from_now)
  end

  let_it_be(:releases, freeze: false) do
    [
      create(:release, project: project, tag: 'v1.0.0', milestones: [milestone]),
      create(:release, project: project, tag: 'v2.0.0', milestones: [second_milestone])
    ]
  end

  let_it_be(:iteration_cadence, freeze: false) { create(:iterations_cadence, group: group) }
  let_it_be(:iteration, freeze: false) { create(:iteration, iterations_cadence: iteration_cadence, group: group) }

  let_it_be(:second_iteration, freeze: false) do
    create(:iteration, iterations_cadence: iteration_cadence, group: group)
  end

  let_it_be(:closed_iteration, freeze: false) do
    create(:iteration, iterations_cadence: iteration_cadence, group: group,
      start_date: 2.days.ago, due_date: 1.day.ago, skip_future_date_validation: true)
  end

  let_it_be(:plan_cadence, freeze: false) do
    create(:iterations_cadence, title: 'plan cadence', group: group)
  end

  let_it_be(:plan_iteration, freeze: false) do
    create(:iteration, :with_due_date, iterations_cadence: plan_cadence, group: group,
      start_date: 1.week.from_now)
  end

  let_it_be(:work_item, freeze: false) do
    create(:work_item, :issue, project: project, title: 'Dependent test issue',
      author: user, assignees: [user], milestone: milestone,
      iteration: iteration, start_date: 5.days.ago, due_date: 10.days.from_now, weight: 3,
      health_status: :on_track)
  end

  let_it_be(:second_work_item, freeze: false) do
    create(:work_item, :issue, project: project, title: 'Second test issue', author: user,
      labels: [label1], assignees: [assignable_user])
  end

  let_it_be(:closed_work_item, freeze: false) do
    create(:work_item, :issue, :closed, project: project, title: 'Closed test issue', author: user)
  end

  # Labelled differently from second_work_item so the label filters return distinct
  # sets rather than collapsing into each other.
  let_it_be(:child_task, freeze: false) do
    create(:work_item, :task, project: project, title: 'Child task', author: second_assignable_user,
      labels: [label2], assignees: [second_assignable_user], milestone: second_milestone)
  end

  let_it_be(:child_task_parent_link, freeze: false) do
    create(:parent_link, work_item: child_task, work_item_parent: second_work_item)
  end

  let_it_be(:second_work_item_note, freeze: false) do
    create(:note, noteable: second_work_item, project: project, author: user, note: 'Test comment')
  end

  let_it_be(:second_work_item_upvote, freeze: false) do
    create(:award_emoji, :upvote, awardable: second_work_item, user: user)
  end

  # Carries the confidential flag and a description so the confidential and
  # search-within filters have something to match on.
  let_it_be(:blocking_work_item, freeze: false) do
    create(:work_item, :issue, project: project, title: 'Blocking issue', author: user,
      confidential: true, description: 'A searchable description')
  end

  let_it_be(:blocking_link, freeze: false) do
    create(:work_item_link, source: blocking_work_item, target: second_work_item, link_type: :blocks)
  end

  let_it_be(:work_item_body_reaction, freeze: false) do
    create(:award_emoji, awardable: work_item, name: '100', user: assignable_user)
  end

  let_it_be(:work_item_reaction_note, freeze: false) do
    create(:note, noteable: work_item, project: project, author: user, note: 'Reaction note')
  end

  let_it_be(:work_item_note_reaction, freeze: false) do
    create(:award_emoji, awardable: work_item_reaction_note, name: 'grinning', user: assignable_user)
  end

  # Created last so it does not renumber the DB ids of the work items above, which
  # the drawer/list fixtures and the hard-coded `workItemId` test helper depend on.
  let_it_be(:linkable_work_item, freeze: false) do
    create(:work_item, :issue, project: project, title: 'Linkable test issue', author: assignable_user)
  end

  let_it_be(:agent_plan_work_item, freeze: false) do
    create(:work_item, :issue, project: project, title: 'Agent plan test issue', author: user)
  end

  let_it_be(:agent_plan, freeze: false) do
    create(:work_item_agent_plan, work_item: agent_plan_work_item, content: 'Existing workplan content')
  end

  let_it_be(:crm, freeze: false) do
    organizations = [
      create(:crm_organization, group: group, name: 'GitLab Inc'),
      create(:crm_organization, group: group, name: 'Acme Corp')
    ]
    contacts = [
      create(:contact, group: group, organization: organizations.first),
      create(:contact, group: group, organization: organizations.first),
      create(:contact, group: group, organization: organizations.second)
    ]

    [second_work_item, blocking_work_item, linkable_work_item].each_with_index do |issue, index|
      create(:issue_customer_relations_contact, issue: issue, contact: contacts[index])
    end

    { organizations: organizations, contacts: contacts }
  end

  let(:licensed_features) do
    {
      epics: true,
      subepics: true,
      issuable_health_status: true,
      issue_weights: true,
      iterations: true,
      blocked_work_items: true,
      work_item_status: true,
      scoped_labels: true,
      custom_fields: true
    }
  end

  base_output_path = 'graphql/work_items/integration/'

  def record_agent_session_notes(noteable, project, user)
    item_version = create(:ai_catalog_item_version, item: create(:ai_catalog_item, :agent, name: 'Developer Agent'))
    workflow = create(:duo_workflows_workflow, :failed, project: project, user: user, drop_reason: 'job_failed',
      ai_catalog_item_version: item_version)

    SystemNoteService.agent_session_started(noteable, project, workflow, user, user)
    SystemNoteService.agent_session_failed(noteable, project, workflow, user)
  end

  # The fields and features the EE REST resolver asks for, shared by every REST list capture.
  def rest_list_params
    {
      fields: 'id,iid,global_id,title,title_html,state,created_at,updated_at,closed_at,reference,' \
        'web_path,web_url,author,external_author,work_item_type,confidential,hidden,user_discussions_count,namespace',
      features: 'labels,assignees,milestone,start_and_due_date,status,health_status,weight,' \
        'iteration,hierarchy,linked_items,award_emoji,development',
      state: 'opened',
      order_by: 'created_at',
      sort: 'desc',
      per_page: 20
    }
  end

  before_all do
    project.add_maintainer(user)
    project.add_developer(assignable_user)

    # Links the drawer work item so its linked-items query returns a row on mount,
    # which the remove-path integration spec relies on. Targets second_work_item so
    # the seeded row's title does not collide with the add-path token selector, which
    # searches for "Linkable test issue". Created in the hook (not a let_it_be) to
    # avoid adding another memoized helper, and because no example references it.
    create(:work_item_link, source: work_item, target: second_work_item, link_type: :relates_to)

    # Gives the drawer work item a pending to-do for the signed-in user so its
    # currentUserTodos widget records a node, which the to-do toggle spec relies on to
    # render in "mark as done" state on mount. Created in the hook for the same reasons
    # as the link above.
    create(:todo, :pending, user: user, project: project, target: work_item)
  end

  before do
    stub_licensed_features(licensed_features)
    sign_in(user)
  end

  describe GraphQL::Query do
    it "#{base_output_path}work_item_metadata.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_metadata.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    # The user is a group member here, so group lists get the permissions a group developer
    # has (bulk edit among them) rather than every permission false.
    it "#{base_output_path}work_item_metadata_group.query.graphql.json" do
      group.add_developer(user)

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_metadata.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: { fullPath: group.full_path })
      expect_graphql_errors_to_be_empty
    end

    # A group label dropdown only lists group labels. These share the project labels' titles,
    # which a group label may do, so the bulk edit spec picks labels by title in both scopes.
    it "#{base_output_path}group_labels.query.graphql.json" do
      group.add_developer(user)
      create(:group_label, group: group, title: 'To Do', color: '#F0AD4E')
      create(:group_label, group: group, title: 'Doing', color: '#5CB85C')

      query = get_graphql_query_as_string(
        'sidebar/components/labels/labels_select_widget/graphql/group_labels.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: group.full_path, searchTerm: '' })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:namespace, :labels, :nodes).pluck('title')).to contain_exactly('To Do', 'Doing')
    end

    it "#{base_output_path}work_item_metadata_anonymous.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_metadata.query.graphql', ee: true
      )
      post_graphql(query, current_user: nil, variables: { fullPath: public_project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_full.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_full.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'opened',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_full_closed.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_full.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'closed',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_full_all.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_full.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'all',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}create_work_item_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/create_work_item_features.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_slim.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_slim.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'opened',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_slim_closed.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_slim.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'closed',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_slim_all.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_slim.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'all',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}search_labels.query.graphql.json" do
      query = get_graphql_query_as_string('work_items/list/graphql/search_labels.query.graphql')
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        isProject: true,
        searchIn: %w[TITLE DESCRIPTION]
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:project, :labels, :nodes)).to be_present
    end

    it "#{base_output_path}get_work_items_count_only.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_count_only.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'opened',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    # One entry per filter the list can apply, in GraphQL variables as the filter bar builds them.
    # The suffix becomes the fixture name, which the MSW handler maps back to.
    assignee = 'assignable_user'
    second_assignee = 'second_assignable_user'
    author = 'assignable_user'
    second_author = 'second_assignable_user'
    milestone_title = 'v1.0'

    list_filters = {
      'with_label' => { labelName: ['To Do'] },
      'without_specific_label' => { not: { labelName: ['To Do'] } },
      'with_no_label' => { labelName: ['None'] },
      'with_any_label' => { labelName: ['Any'] },
      'with_any_of_labels' => { or: { labelNames: ['To Do', 'Doing'] } },
      'with_my_reaction' => { myReactionEmoji: AwardEmoji::THUMBS_UP },
      'without_my_reaction' => { not: { myReactionEmoji: AwardEmoji::THUMBS_UP } },
      'with_no_reaction' => { myReactionEmoji: 'None' },
      'with_any_reaction' => { myReactionEmoji: 'Any' },
      'confidential' => { confidential: true },
      'not_confidential' => { confidential: false },
      'matching_title' => { search: 'Dependent', in: ['TITLE'] },
      'matching_description' => { search: 'searchable', in: ['DESCRIPTION'] },
      'with_assignee' => { assigneeUsernames: [assignee] },
      'without_specific_assignee' => { not: { assigneeUsernames: [assignee] } },
      'with_no_assignee' => { assigneeWildcardId: 'NONE' },
      'with_any_assignee' => { assigneeWildcardId: 'ANY' },
      'with_any_of_assignees' => {
        or: { assigneeUsernames: [assignee, second_assignee] }
      },
      'with_author' => { authorUsername: author },
      'without_author' => { not: { authorUsername: [author] } },
      'with_any_of_authors' => {
        or: { authorUsernames: [author, second_author] }
      },
      'with_milestone' => { milestoneTitle: [milestone_title] },
      'without_specific_milestone' => { not: { milestoneTitle: [milestone_title] } },
      'with_no_milestone' => { milestoneWildcardId: 'NONE' },
      'with_any_milestone' => { milestoneWildcardId: 'ANY' },
      'with_upcoming_milestone' => { milestoneWildcardId: 'UPCOMING' },
      'with_started_milestone' => { milestoneWildcardId: 'STARTED' },
      'with_release' => { releaseTag: ['v1.0.0'] },
      'without_specific_release' => { not: { releaseTag: ['v1.0.0'] } },
      'with_no_release' => { releaseTagWildcardId: 'NONE' },
      'with_any_release' => { releaseTagWildcardId: 'ANY' }
    }

    # Only the params that change the response: projects need include_archived to list archived
    # projects, and groups need include_descendants to include their projects' items.
    project_rest_params = { include_archived: true }.freeze
    group_rest_params = { include_descendants: true }.freeze

    # Mirrors convertGraphQLVarsToRestParams in rest_filter_params_mapper.js, so each capture
    # sends the params the list sends for that filter.
    def rest_filter_params(variables)
      variables.to_h do |key, value|
        rest_key = key.to_s.underscore
        rest_value =
          case rest_key
          when 'not', 'or' then rest_filter_params(value)
          when 'in' then Array(value).first.downcase
          when 'work_item_type_ids' then Array(value).map { |gid| GlobalID.parse(gid).model_id }
          when /_wildcard_id\z/ then value.capitalize
          else value
          end

        [rest_key, rest_value]
      end
    end

    def expect_rest_list_capture(path, params = {})
      get api(path, user), params: rest_list_params.merge(params)

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response).to be_present
    end

    %w[opened closed all].each do |state|
      it "#{base_output_path}rest_work_items_list_#{state}.json" do
        expect_rest_list_capture(
          "/namespaces/#{project.full_path}/-/work_items", project_rest_params.merge(state: state)
        )
      end
    end

    it "#{base_output_path}rest_work_items_list_group.json" do
      expect_rest_list_capture("/namespaces/#{group.full_path}/-/work_items", group_rest_params)
    end

    # The epics list is the group work items list filtered to the Epic type, which is where
    # group_epics_path redirects. A separate group keeps these epics out of the *_group fixtures.
    context 'with a group of epics' do
      let_it_be(:epics_group) { create(:group) }
      let_it_be(:epics) do
        %w[First Second].map { |title| create(:work_item, :epic, namespace: epics_group, title: "#{title} test epic") }
      end

      # rubocop:disable RSpec/BeforeAllRoleAssignment -- before_all leaks into other specs
      before do
        epics_group.add_developer(user)
      end
      # rubocop:enable RSpec/BeforeAllRoleAssignment

      it "#{base_output_path}rest_work_items_list_group_epics.json" do
        expect_rest_list_capture(
          "/namespaces/#{epics_group.full_path}/-/work_items",
          group_rest_params.merge(work_item_type_ids: [epics.first.work_item_type.to_global_id.model_id])
        )
      end
    end

    crm_filters = %w[
      with_crm_organization with_second_crm_organization
      with_crm_contact with_second_crm_contact
    ].freeze

    group_crm_filters = %w[with_crm_organization with_crm_contact].freeze

    def crm_filter_variables(suffix)
      case suffix
      when 'with_crm_organization' then { crmOrganizationId: crm[:organizations].first.id.to_s }
      when 'with_second_crm_organization' then { crmOrganizationId: crm[:organizations].second.id.to_s }
      when 'with_crm_contact' then { crmContactId: crm[:contacts].first.id.to_s }
      when 'with_second_crm_contact' then { crmContactId: crm[:contacts].second.id.to_s }
      end
    end

    crm_namespaces = { '' => :project, 'group_' => :group }.freeze

    context 'with CRM filters' do
      # rubocop:disable RSpec/BeforeAllRoleAssignment -- before_all leaks into other specs
      before do
        group.add_developer(user)
      end
      # rubocop:enable RSpec/BeforeAllRoleAssignment

      crm_namespaces.each do |prefix, namespace|
        (namespace == :group ? group_crm_filters : crm_filters).each do |suffix|
          it "#{base_output_path}rest_work_items_list_#{prefix}#{suffix}.json" do
            filter_params = rest_filter_params(crm_filter_variables(suffix))

            if namespace == :group
              expect_rest_list_capture(
                "/namespaces/#{group.full_path}/-/work_items", group_rest_params.merge(filter_params)
              )
            else
              expect_rest_list_capture(
                "/namespaces/#{project.full_path}/-/work_items", project_rest_params.merge(filter_params)
              )
            end
          end
        end
      end
    end

    list_filters.each do |suffix, filter_variables|
      it "#{base_output_path}rest_work_items_list_#{suffix}.json" do
        expect_rest_list_capture(
          "/namespaces/#{project.full_path}/-/work_items",
          project_rest_params.merge(rest_filter_params(filter_variables))
        )
      end
    end

    it "#{base_output_path}namespace_work_item_features.query.graphql.json" do
      allow_unlimited_graphql_complexity

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_by_iid.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}namespace_work_item_features_with_label.query.graphql.json" do
      allow_unlimited_graphql_complexity
      WorkItem.find(work_item.id).update!(labels: [label1])

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_by_iid.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:namespace, :work_item, :features, :labels, :labels, :nodes).pluck('title'))
        .to contain_exactly(label1.title)
    end

    # The status widget is licence gated, so an unlicensed namespace leaves it out of the
    # payload altogether.
    it "#{base_output_path}namespace_work_item_features_status_unlicensed.query.graphql.json" do
      allow_unlimited_graphql_complexity
      stub_licensed_features(licensed_features.merge(work_item_status: false))

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_by_iid.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # Health status and iteration are licence gated the same way status is. Iteration is
    # also a group-only feature, so a project in a personal namespace drops it from the
    # payload exactly like an unlicensed one does (GROUP_ONLY_LICENSED_FEATURES, covered in
    # ee/spec/models/ee/project_spec.rb). The frontend only sees the missing feature, so one
    # capture covers both cases.
    {
      'health_status' => { licence: :issuable_health_status, feature: 'healthStatus' },
      'iteration' => { licence: :iterations, feature: 'iteration' }
    }.each do |name, gate|
      it "#{base_output_path}namespace_work_item_features_#{name}_unlicensed.query.graphql.json" do
        allow_unlimited_graphql_complexity
        stub_licensed_features(licensed_features.merge(gate[:licence] => false))

        query = get_graphql_query_as_string(
          'work_items/graphql/work_item_by_iid.query.graphql'
        )
        post_graphql(query, current_user: user, variables: {
          fullPath: project.full_path,
          iid: work_item.iid.to_s
        })
        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:namespace, :work_item, :features)).to include(gate[:feature] => nil)
      end
    end

    task_lists = {
      'multiple' => <<~MARKDOWN,
        This is a task list:

        - [ ] Incomplete entry 1
        - [x] Complete entry 1
        - [ ] Incomplete entry 2
        - [x] Complete entry 2
        - [ ] Incomplete entry 3
        - [ ] Incomplete entry 4
      MARKDOWN
      'single_incomplete' => <<~MARKDOWN,
        This is a task list:

        - [ ] Incomplete entry 1
      MARKDOWN
      'single_complete' => <<~MARKDOWN,
        This is a task list:

        - [x] Complete entry 1
      MARKDOWN
      'commented' => <<~MARKDOWN,
        <!-- comment text -->

        text

        <!-- - [ ] commented out task -->

        <!--
        - [ ] a
        -->

        - [ ] b
      MARKDOWN
      'code_block' => <<~MARKDOWN,
        ```
        - [ ] a
        ```

        - [ ] b
      MARKDOWN
      'summary_without_blank_line' => <<~MARKDOWN,
        <details>
        <summary>No blank line after summary element breaks task list</summary>
        1. [ ] People Ops: do such and such
        </details>

        * [ ] Task 1
      MARKDOWN
      'summary_with_blank_line' => <<~MARKDOWN
        <details open>
        <summary>Valid detail/summary with tasklist</summary>

        - [ ] People Ops: do such and such

        </details>

        * [x] Task 1
      MARKDOWN
    }

    task_lists.each do |name, description|
      it "#{base_output_path}namespace_work_item_features_task_list_#{name}.query.graphql.json" do
        allow_unlimited_graphql_complexity
        WorkItem.find(work_item.id).update!(description: description)

        query = get_graphql_query_as_string(
          'work_items/graphql/work_item_by_iid.query.graphql'
        )
        post_graphql(query, current_user: user, variables: {
          fullPath: project.full_path,
          iid: work_item.iid.to_s
        })
        expect_graphql_errors_to_be_empty
      end
    end

    task_lists.slice('multiple', 'single_incomplete', 'single_complete').each do |name, note|
      it "#{base_output_path}work_item_notes_by_iid_features_task_list_#{name}.query.graphql.json" do
        allow_unlimited_graphql_complexity
        create(:note, noteable: work_item, project: project, author: user, note: note)

        query = get_graphql_query_as_string(
          'work_items/graphql/notes/work_item_notes_by_iid.query.graphql'
        )
        post_graphql(query, current_user: user, variables: {
          fullPath: project.full_path,
          iid: work_item.iid.to_s
        })
        expect_graphql_errors_to_be_empty
      end
    end

    it "#{base_output_path}work_item_notes_by_iid_features_task_list_multiple_other_author.query.graphql.json" do
      allow_unlimited_graphql_complexity
      create(:note, noteable: work_item, project: project, author: user, note: task_lists['multiple'])

      query = get_graphql_query_as_string(
        'work_items/graphql/notes/work_item_notes_by_iid.query.graphql'
      )
      post_graphql(query, current_user: create(:user, guest_of: project), variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}current_user.query.graphql.json" do
      query = get_graphql_query_as_string(
        'graphql_shared/queries/current_user.query.graphql'
      )
      post_graphql(query, current_user: user)
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_user.query.graphql.json" do
      query = get_graphql_query_as_string(
        'graphql_shared/queries/get_user_callouts.query.graphql'
      )
      post_graphql(query, current_user: user)
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}workspace_permissions.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/workspace_permissions.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}namespace_work_item_types.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/namespace_work_item_types.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_ancestors_query.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_ancestors.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_notes_by_iid_features.query.graphql.json" do
      allow_unlimited_graphql_complexity

      query = get_graphql_query_as_string(
        'work_items/graphql/notes/work_item_notes_by_iid.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_notes_by_iid_features_agent_session.query.graphql.json" do
      allow_unlimited_graphql_complexity
      record_agent_session_notes(work_item, project, user)

      query = get_graphql_query_as_string(
        'work_items/graphql/notes/work_item_notes_by_iid.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty

      session_notes = graphql_dig_at(graphql_data, :namespace, :work_item, :features, :notes, :discussions, :nodes)
        .flat_map { |discussion| discussion.dig('notes', 'nodes') }
        .select { |note| note['agentPresence'] }

      expect(session_notes.pluck('agentSessionAction')).to contain_exactly('STARTED', 'FAILED')
    end

    it "#{base_output_path}work_item_agent_presence.query.graphql.json" do
      query = get_graphql_query_as_string('work_items/graphql/work_item_agent_presence.query.graphql', ee: true)
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_decisions.query.graphql.json" do
      stub_licensed_features(licensed_features.merge(ai_workflows: true))

      # The open decision GitLab Duo opens for the question the notes fixture's DUO_QUESTION
      # variant posts on this thread, so the options match that question's labels.
      decision = create(:work_item_decision, work_item: work_item, author: user,
        question: 'Reject or throttle over-limit requests?', discussion_id: work_item_reaction_note.discussion_id)
      create(:work_item_decision_option, decision: decision, content: 'Reject immediately')
      create(:work_item_decision_option, decision: decision, content: 'Throttle')

      query = get_graphql_query_as_string(
        'work_items/components/decision_log/graphql/decision_log.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # The project has no factory setup, so the work item can be neither sent nor in the factory.
    it "#{base_output_path}work_item_software_factory.query.graphql.json" do
      stub_licensed_features(licensed_features.merge(ai_workflows: true))
      stub_ee_application_setting(duo_features_enabled: true)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_software_factory.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: { id: work_item.to_global_id.to_s })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:work_item, :features, :agent_plan, :software_factory))
        .to include('canSend' => false, 'inFactory' => false)
    end

    it "#{base_output_path}work_item_linked_items_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_linked_items.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # Adds a "blocks" and an "is blocked by" link next to the seeded "relates to" one,
    # so the linked items spec can check each relationship category renders.
    it "#{base_output_path}work_item_linked_items_all_categories_features.query.graphql.json" do
      blocker = create(:work_item, :issue, project: project, title: 'Blocker issue', author: user)
      create(:work_item_link, source: work_item, target: blocking_work_item, link_type: :blocks)
      create(:work_item_link, source: blocker, target: work_item, link_type: :blocks)

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_linked_items.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:namespace, :work_item, :features, :linked_items, :linked_items, :nodes)
        .pluck('linkType')).to contain_exactly('relates_to', 'blocks', 'is_blocked_by')
    end

    # Created inside the example so the transaction rolls it back and the base fixture
    # above keeps its single open linked item.
    it "#{base_output_path}work_item_linked_items_with_closed_features.query.graphql.json" do
      create(:work_item_link, source: work_item, target: closed_work_item, link_type: :relates_to)

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_linked_items.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_current_user_todos_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_current_user_todos.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_crm_contacts_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_crm_contacts.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # The contacts dropdown searches the root group. Its query is named `contacts`.
    # Reading and setting contacts needs group membership, so both CRM captures add it.
    it "#{base_output_path}get_group_contacts.query.graphql.json" do
      group.add_reporter(user)
      query = get_graphql_query_as_string('crm/contacts/components/graphql/get_group_contacts.query.graphql')
      post_graphql(query, current_user: user, variables: { groupFullPath: group.full_path, searchTerm: '' })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_linked_resources_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_linked_resources.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_allowed_work_item_child_types.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_allowed_children.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_allowed_work_item_parent_types.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_allowed_parent_types.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_item_notifications_by_id_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/get_work_item_notifications_by_id.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # Notifications toggle fixtures for a non-member and for an anonymous visitor.
    #
    # These must describe the same `work_item` the list fixtures show. A separate public
    # project does not work: its payload has different namespace and work item ids, Apollo
    # caches them as a second entity under the same `namespace(fullPath:)` field, and the
    # drawer's detail query refetches in a loop. So `project` is made public per example instead.
    { 'non_member' => :non_member, 'anonymous' => nil }.each do |auth_suffix, reader|
      context "when the reader is #{auth_suffix.tr('_', ' ')}" do
        before do
          # `reload` first: the records are shared across examples and keep the previous
          # example's in-memory values, so `update!` alone would have nothing to write.
          project.reload.update!(visibility_level: Gitlab::VisibilityLevel::PUBLIC)
          # The harness's current user is `user`. If `user` is also the author, the actions
          # dropdown renders an empty group for a reader who cannot delete, and crashes.
          # See https://gitlab.com/gitlab-org/gitlab/-/work_items/634268
          work_item.reload.update!(author: assignable_user)
          # `sign_in(user)` above also authenticates GraphQL requests. `current_user: nil`
          # alone does not make the capture anonymous.
          # See https://gitlab.com/gitlab-org/gitlab/-/work_items/634269
          sign_out(user) if reader.nil?
        end

        it "#{base_output_path}namespace_work_item_#{auth_suffix}_features.query.graphql.json" do
          allow_unlimited_graphql_complexity

          query = get_graphql_query_as_string(
            'work_items/graphql/work_item_by_iid.query.graphql'
          )
          post_graphql(query, current_user: reader && send(reader), variables: {
            fullPath: project.full_path,
            iid: work_item.iid.to_s
          })
          expect_graphql_errors_to_be_empty
        end

        it "#{base_output_path}get_work_item_notifications_by_id_#{auth_suffix}_features.query.graphql.json" do
          query = get_graphql_query_as_string(
            'work_items/graphql/get_work_item_notifications_by_id.query.graphql'
          )
          post_graphql(query, current_user: reader && send(reader), variables: {
            id: work_item.to_global_id.to_s
          })
          expect_graphql_errors_to_be_empty
        end

        # Only the signed-out drawer spec reads this. The merge request is created inside the
        # example so the transaction rolls it back and the base development fixture stays empty.
        if reader.nil?
          it "#{base_output_path}work_item_development_with_merge_request_#{auth_suffix}_features.query.graphql.json" do
            merge_request = create(:merge_request, source_project: project, title: 'Related Merge Request')
            create(:merge_request_issue, merge_request: merge_request, issue: work_item)

            query = get_graphql_query_as_string(
              'work_items/graphql/work_item_development.query.graphql'
            )
            post_graphql(query, current_user: nil, variables: {
              id: work_item.to_global_id.to_s
            })
            expect_graphql_errors_to_be_empty
          end
        end
      end
    end

    it "#{base_output_path}work_item_tree_query_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_tree.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # The children spec needs a tree that has children, but every other drawer spec reads
    # the childless tree above. The child records are created inside these examples so the
    # per-example transaction rolls them back, which keeps the base fixtures unchanged.
    # They reuse `label1`, `milestone` and `assignable_user` for the same reason: a new
    # project label or milestone would reorder the shared projectLabels and
    # projectMilestones fixtures that the drawer specs index into.
    def create_tree_child
      child = create(:work_item, :task, project: project, title: 'Visible child task', author: user,
        labels: [label1], assignees: [assignable_user], milestone: milestone)
      create(:parent_link, work_item: child, work_item_parent: work_item)
      child
    end

    it "#{base_output_path}work_item_tree_query_with_children_features.query.graphql.json" do
      create_tree_child

      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_tree.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    # Removing a child from the tree clears its parent, and the toast's Undo sets it again.
    { 'remove' => nil, 'restore' => :work_item }.each do |action, parent|
      it "#{base_output_path}update_work_item_#{action}_parent.mutation.graphql.json" do
        child = create_tree_child
        child.parent_link.destroy! if parent

        mutation = get_graphql_query_as_string('work_items/graphql/update_work_item.mutation.graphql')
        post_graphql(mutation, current_user: user, variables: {
          input: {
            id: child.to_global_id.to_s,
            hierarchyWidget: { parentId: parent && work_item.to_global_id.to_s }
          }
        })
        expect_graphql_errors_to_be_empty
      end
    end

    # The project picker in the work item tree's add-child form runs this as soon as the
    # form opens.
    it "#{base_output_path}namespace_projects_for_links_widget.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/namespace_projects_for_links_widget.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: group.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_generate_description_permissions.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/ai_permissions_for_project.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_work_item_award_emojis_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/award_emoji.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_participants_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_participants.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_item_design_list_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/components/design_management/graphql/design_collection.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}namespace_paths.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/namespace_paths.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_vulnerabilities_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_vulnerabilities.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}namespace_merge_requests_enabled.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/namespace_merge_requests_enabled.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_project_root_ref.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/get_project_root_ref.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { projectFullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_development_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_development.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        id: work_item.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}group_workspace_permissions.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/group_workspace_permissions.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: group.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}has_work_items.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/has_work_items.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_related_item.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_related_item.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { id: work_item.to_global_id.to_s })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_description_templates_list.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_description_templates_list.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_labels.query.graphql.json" do
      query = get_graphql_query_as_string(
        'sidebar/components/labels/labels_select_widget/graphql/project_labels.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        searchTerm: ''
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_available_bulk_edit_widgets.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_available_bulk_edit_widgets.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        ids: [work_item.work_item_type.to_global_id.to_s, child_task.work_item_type.to_global_id.to_s]
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}workspace_autocomplete_users_search.query.graphql.json" do
      query = get_graphql_query_as_string(
        'graphql_shared/queries/workspace_autocomplete_users.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        search: '',
        isProject: true
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_user_work_items_preferences.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/get_user_preferences.query.graphql'
      )
      issue_type = build(:work_item_system_defined_type, :issue)
      post_graphql(query, current_user: user, variables: {
        namespace: project.full_path,
        workItemTypeId: issue_type.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}namespace_custom_field_names.query.graphql.json" do
      query = get_graphql_query_as_string(
        'vue_shared/components/filtered_search_bar/queries/custom_field_names.query.graphql',
        ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        active: true
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_types_configuration.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_types_configuration.query.graphql'
      )
      post_graphql(query, current_user: user, variables: { fullPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_milestones.query.graphql.json" do
      query = get_graphql_query_as_string(
        'sidebar/queries/project_milestones.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        title: '',
        state: 'active',
        first: 20
      })
      expect_graphql_errors_to_be_empty
    end

    # The sidebar dropdown leaves ordering to the server (EXPIRED_LAST_DUE_DATE_ASC), so this
    # records what it returns once expired and undated milestones exist alongside dated ones.
    # Created inside the example so the shared seed, and every spec reading it, stays as is.
    it "#{base_output_path}project_milestones_with_expired.query.graphql.json" do
      create(:milestone, project: project, title: 'Expired milestone', due_date: 5.days.ago)
      create(:milestone, project: project, title: 'Undated milestone')

      query = get_graphql_query_as_string(
        'sidebar/queries/project_milestones.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        title: '',
        state: 'active',
        first: 20
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:namespace, :attributes, :nodes).pluck('expired')).to include(true)
    end

    it "#{base_output_path}project_milestones_with_markup.query.graphql.json" do
      markup_title = '">&lt;img src=x onerror=alert(document.domain)&gt;'
      create(:milestone, project: project, title: markup_title)

      query = get_graphql_query_as_string(
        'sidebar/queries/project_milestones.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        title: '',
        state: 'active',
        first: 20
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:namespace, :attributes, :nodes).pluck('title')).to include(markup_title)
    end

    # A group label and a label whose title is markup, alongside the seeded project labels,
    # so the dropdown spec can check both are listed and the markup renders as text.
    it "#{base_output_path}project_labels_with_group_and_markup.query.graphql.json" do
      create(:group_label, group: group, title: 'Group label')
      create(:label, project: project, title: '<script>alert("xss");</script>')

      query = get_graphql_query_as_string(
        'sidebar/components/labels/labels_select_widget/graphql/project_labels.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        searchTerm: ''
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_iterations.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/project_iterations.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        title: '',
        state: 'opened'
      })
      expect_graphql_errors_to_be_empty

      # The dropdown renders whatever this returns, so `state: opened` is the only thing
      # keeping the closed iteration out of it.
      ids = graphql_data_at(:namespace, :attributes, :nodes).pluck('id')
      expect(ids).to contain_exactly(
        iteration.to_global_id.to_s,
        second_iteration.to_global_id.to_s,
        plan_iteration.to_global_id.to_s
      )
    end

    it "#{base_output_path}project_iterations_search.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/project_iterations.query.graphql', ee: true
      )
      # The widget wraps the typed search term in quotes before sending it.
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        title: '"plan"',
        state: 'opened'
      })
      expect_graphql_errors_to_be_empty

      ids = graphql_data_at(:namespace, :attributes, :nodes).pluck('id')
      expect(ids).to contain_exactly(plan_iteration.to_global_id.to_s)
    end

    it "#{base_output_path}get_duo_workflow_status_check.query.graphql.json" do
      query = get_graphql_query_as_string(
        'ai/graphql/get_duo_workflow_status_check.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: { projectPath: project.full_path })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_email_participants_by_iid_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/notes/work_item_email_participants_by_iid.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_configured_flows.query.graphql.json" do
      query = get_graphql_query_as_string(
        'ai/graphql/get_configured_flows.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        projectId: project.to_global_id.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}open_child_item_count.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/open_child_count.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: second_work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_time_tracking_features.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/work_item_time_tracking.query.graphql'
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: work_item.iid.to_s
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}get_work_items_rest.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/list/graphql/get_work_items_rest.query.graphql', ee: true
      )
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        sort: 'CREATED_DESC',
        state: 'opened',
        firstPageSize: 20
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}project_work_items.query.graphql.json" do
      query = get_graphql_query_as_string(
        'work_items/graphql/project_work_items.query.graphql'
      )
      # Scope the search to the single linkable item so the token selector in the
      # linked-items spec returns one predictable result to click.
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        searchTerm: 'Linkable test issue'
      })
      expect_graphql_errors_to_be_empty
    end
  end

  describe 'REST endpoints' do
    it "#{base_output_path}can_create_branch.json" do
      get "/#{project.full_path}/-/issues/#{work_item.iid}/can_create_branch.json"

      expect(response).to be_successful
    end
  end

  describe 'Mutations' do
    let(:create_work_item_variables) do
      issue_type = build(:work_item_system_defined_type, :issue)

      # The create form always asks for the `features` shape.
      {
        input: {
          namespacePath: project.full_path,
          title: 'New test issue',
          workItemTypeId: issue_type.to_global_id.to_s
        }
      }
    end

    let(:create_work_item_mutation) do
      get_graphql_query_as_string('work_items/graphql/create_work_item.mutation.graphql')
    end

    it "#{base_output_path}update_work_item.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/update_work_item.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          title: work_item.title
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}update_work_item_labels.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/update_work_item.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          labelsWidget: {
            addLabelIds: [label2.to_global_id.to_s]
          }
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}create_label.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'sidebar/components/labels/labels_select_widget/graphql/create_label.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        title: 'wontfix',
        color: '#cc338b',
        projectPath: project.full_path
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:label_create, :errors)).to be_empty
    end

    # The title is taken by a seeded label, so the mutation succeeds at the GraphQL level and
    # reports the clash in `errors`, which is what the create form surfaces.
    it "#{base_output_path}create_label_duplicate_title.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'sidebar/components/labels/labels_select_widget/graphql/create_label.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        title: label1.title,
        color: '#cc338b',
        projectPath: project.full_path
      })
      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:label_create, :errors)).to be_present
    end

    it "#{base_output_path}update_work_item_milestone.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/update_work_item.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          milestoneWidget: {
            milestoneId: milestone.to_global_id.to_s
          }
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}create_work_item_note.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/notes/create_work_item_note.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          noteableId: work_item.to_global_id.to_s,
          body: 'Test comment from drawer'
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}create_work_item.mutation.graphql.json" do
      post_graphql(create_work_item_mutation, current_user: user, variables: create_work_item_variables)

      expect_graphql_errors_to_be_empty
    end

    # The create form inside the work item tree sends a parent, so the response carries a
    # task rather than the stand-alone issue the base fixture records. Served as the
    # CHILD_TASK variant of createWorkItem.
    it "#{base_output_path}create_child_work_item.mutation.graphql.json" do
      task_type = build(:work_item_system_defined_type, :task)

      post_graphql(create_work_item_mutation, current_user: user, variables: {
        input: {
          namespacePath: project.full_path,
          title: 'New child task',
          workItemTypeId: task_type.to_global_id.to_s,
          hierarchyWidget: { parentId: work_item.to_global_id.to_s }
        }
      })

      expect_graphql_errors_to_be_empty
    end

    # The app redirects to the new work item after creating it, so this captures the detail
    # query against the item the create mutation above makes, keeping the two iids in sync.
    it "#{base_output_path}namespace_work_item_created_features.query.graphql.json" do
      allow_unlimited_graphql_complexity

      post_graphql(create_work_item_mutation, current_user: user, variables: create_work_item_variables)
      created_iid = graphql_data.dig('workItemCreate', 'workItem', 'iid')

      query = get_graphql_query_as_string('work_items/graphql/work_item_by_iid.query.graphql')
      post_graphql(query, current_user: user, variables: {
        fullPath: project.full_path,
        iid: created_iid
      })

      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}update_work_item_assignees.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/update_work_item.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          assigneesWidget: {
            assigneeIds: [assignable_user.to_global_id.to_s]
          }
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}add_linked_items_features.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/add_linked_items.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          linkType: 'RELATED',
          workItemsIds: [closed_work_item.to_global_id.to_s]
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}remove_linked_items.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/remove_linked_items.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: second_work_item.to_global_id.to_s,
          workItemsIds: [blocking_work_item.to_global_id.to_s]
        }
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}work_item_update_crm_contacts.mutation.graphql.json" do
      group.add_reporter(user)
      mutation = get_graphql_query_as_string(
        'work_items/graphql/update_work_item_crm_contacts.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          crmContactsWidget: { contactIds: [crm[:contacts].first.to_global_id.to_s] }
        },
        useWorkItemFeatures: true
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}update_work_item_time_tracking.mutation.graphql.json" do
      mutation = get_graphql_query_as_string(
        'work_items/graphql/update_work_item_time_tracking.mutation.graphql'
      )
      post_graphql(mutation, current_user: user, variables: {
        input: {
          id: work_item.to_global_id.to_s,
          timeTrackingWidget: { timelog: { timeSpent: '1d', summary: 'First summary' } }
        },
        useWorkItemFeatures: true
      })
      expect_graphql_errors_to_be_empty
    end

    it "#{base_output_path}delete_timelog.mutation.graphql.json" do
      timelog = create(:issue_timelog, issue: Issue.find(work_item.id), user: user)
      mutation = get_graphql_query_as_string('sidebar/queries/delete_timelog.mutation.graphql')
      post_graphql(mutation, current_user: user, variables: { input: { id: timelog.to_global_id.to_s } })
      expect_graphql_errors_to_be_empty
    end
  end

  describe API::WorkItems::List do
    let(:list_params) { rest_list_params.slice(:fields, :features) }

    it "#{base_output_path}rest_work_items_list.json" do
      get api("/namespaces/#{project.full_path}/-/work_items", user), params: list_params

      expect(response).to have_gitlab_http_status(:ok)
    end

    # The list rows carry a status of their own, and they land on the same cached work item
    # as the detail query's, so an unlicensed namespace has to be captured here too.
    it "#{base_output_path}rest_work_items_list_status_unlicensed.json" do
      stub_licensed_features(licensed_features.merge(work_item_status: false))

      get api("/namespaces/#{project.full_path}/-/work_items", user), params: list_params

      expect(response).to have_gitlab_http_status(:ok)
    end

    { 'health_status' => :issuable_health_status, 'iteration' => :iterations }.each do |name, licence|
      it "#{base_output_path}rest_work_items_list_#{name}_unlicensed.json" do
        stub_licensed_features(licensed_features.merge(licence => false))

        get api("/namespaces/#{project.full_path}/-/work_items", user), params: list_params

        expect(response).to have_gitlab_http_status(:ok)
      end
    end
  end
end
# rubocop:enable RSpec/MultipleMemoizedHelpers
