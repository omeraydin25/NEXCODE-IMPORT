# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Work item child types read with a granular token', feature_category: :team_planning do
  include GraphqlHelpers

  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:user) { create(:user, reporter_of: group) }

  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  describe 'Milestone.stats' do
    let_it_be(:milestone) { create(:milestone, project: project) }

    let(:boundary_object) { project }
    let(:query) { graphql_query_for(:milestone, { id: global_id_of(milestone) }, 'stats { totalIssuesCount }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_milestone do
      let(:skipped_data_path) { %i[milestone stats] }
    end
  end

  describe 'timelogCategories' do
    let_it_be(:group_category) { create(:timelog_category, namespace: group) }
    let_it_be(:project_category) { create(:timelog_category, namespace: project.project_namespace) }

    let(:fields) { 'timelogCategories { nodes { name } }' }

    context 'when querying through the group' do
      let(:boundary_object) { group }
      let(:query) { graphql_query_for(:group, { full_path: group.full_path }, fields) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_namespace] do
        let(:skipped_data_path) { %i[group timelog_categories nodes] }
      end
    end

    context 'when querying through the namespace' do
      let(:boundary_object) { group }
      let(:query) { graphql_query_for(:namespace, { full_path: group.full_path }, fields) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_namespace do
        let(:skipped_data_path) { %i[namespace timelog_categories nodes] }
      end
    end

    context 'when querying through the project' do
      let(:boundary_object) { project }
      let(:query) { graphql_query_for(:project, { full_path: project.full_path }, fields) }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_namespace] do
        let(:skipped_data_path) { %i[project timelog_categories nodes] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { %i[project timelog_categories] }
      end
    end
  end

  describe 'work item widgets' do
    let_it_be(:work_item) { create(:work_item, project: project, time_estimate: 3600) }

    let(:boundary_object) { project }
    let(:query) { graphql_query_for(:work_item, { id: global_id_of(work_item) }, "features { #{fields} }") }

    context 'when querying the time tracking attributes' do
      let(:fields) { 'timeTracking { humanReadableAttributes { timeEstimate } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:skipped_data_path) { %i[work_item features time_tracking human_readable_attributes] }
      end
    end

    context 'when querying the error tracking stack trace' do
      let_it_be(:sentry_issue) { create(:sentry_issue, issue: work_item) }

      let(:fields) { 'errorTracking { stackTrace { nodes { filename context { lineNumber } } } }' }
      let(:latest_event) do
        instance_double(Gitlab::ErrorTracking::ErrorEvent,
          issue_id: sentry_issue.sentry_issue_identifier,
          date_received: 1.day.ago,
          stack_trace_entries: [{ 'filename' => 'test.rb', 'lineNo' => 2, 'context' => [[2, 'yes']] }])
      end

      before do
        allow_next_instance_of(ErrorTracking::IssueLatestEventService) do |instance|
          allow(instance).to receive(:execute).and_return({ status: :success, latest_event: latest_event })
        end
      end

      %i[filename context].each do |field|
        it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
          :read_work_item do
          let(:skipped_data_path) { [:work_item, :features, :error_tracking, :stack_trace, :nodes, field] }
        end
      end
    end

    context 'when querying the counts of the hierarchy' do
      let_it_be(:child) { create(:work_item, :task, project: project) }

      before_all do
        create(:parent_link, work_item_parent: work_item, work_item: child)
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:fields) { 'hierarchy { rolledUpCountsByType { countsByState { all } } }' }
        let(:skipped_data_path) { %i[work_item features hierarchy rolled_up_counts_by_type counts_by_state all] }
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:fields) { 'hierarchy { depthLimitReachedByType { workItemType { name } } }' }
        let(:skipped_data_path) do
          %i[work_item features hierarchy depth_limit_reached_by_type work_item_type name]
        end
      end
    end

    context 'when querying the task completion status of the description' do
      let_it_be(:work_item) { create(:work_item, project: project, description: "- [x] one\n- [ ] two") }

      let(:fields) { 'description { taskCompletionStatus { count } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:skipped_data_path) { %i[work_item features description task_completion_status count] }
      end
    end

    context 'when querying the email participants' do
      let_it_be(:participant) { create(:issue_email_participant, issue: work_item) }

      let(:fields) { 'emailParticipants { emailParticipants { nodes { email } } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:skipped_data_path) { %i[work_item features email_participants email_participants nodes email] }
      end
    end

    context 'when querying the linked resources' do
      let_it_be(:zoom_meeting) { create(:zoom_meeting, issue: work_item, project: project) }

      let(:fields) { 'linkedResources { linkedResources { nodes { url } } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:skipped_data_path) { %i[work_item features linked_resources linked_resources nodes url] }
      end
    end

    context 'when querying the emoji reactions' do
      let_it_be(:award_emoji) { create(:award_emoji, awardable: work_item, user: user) }

      let(:fields) { 'awardEmoji { awardEmoji { nodes { name } } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:skipped_data_path) { %i[work_item features award_emoji award_emoji nodes name] }
      end
    end
  end

  describe 'WorkItem.widgets' do
    let_it_be(:work_item) { create(:work_item, project: project, description: 'widget description') }

    let(:boundary_object) { project }
    let(:query) do
      graphql_query_for(:work_item, { id: global_id_of(work_item) },
        'widgets { ... on WorkItemWidgetDescription { description } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_work_item do
      let(:skipped_data_path) { %i[work_item widgets description] }
    end
  end

  describe 'Group.customEmoji' do
    let_it_be(:custom_emoji) { create(:custom_emoji, group: group) }

    let(:boundary_object) { group }
    let(:query) do
      graphql_query_for(:group, { full_path: group.full_path },
        'customEmoji { nodes { userPermissions { readCustomEmoji } } }')
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_custom_emoji] do
      let(:skipped_data_path) { %i[group custom_emoji nodes user_permissions read_custom_emoji] }
    end
  end

  describe 'WorkItem.commentTemplatesPaths' do
    let_it_be(:work_item) { create(:work_item, project: project) }

    let(:boundary_object) { project }
    let(:query) { graphql_query_for(:work_item, { id: global_id_of(work_item) }, 'commentTemplatesPaths { text }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_work_item do
      let(:skipped_data_path) { %i[work_item comment_templates_paths text] }
    end
  end

  describe 'userPermissions' do
    let(:boundary_object) { project }

    context 'when querying an issue' do
      let_it_be(:issue) { create(:issue, project: project) }

      let(:query) { graphql_query_for(:issue, { id: global_id_of(issue) }, 'userPermissions { readIssue }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_issue do
        let(:skipped_data_path) { %i[issue user_permissions read_issue] }
      end
    end

    context 'when querying a merge request' do
      let_it_be(:merge_request) { create(:merge_request, source_project: project) }

      let(:query) do
        graphql_query_for(:merge_request, { id: global_id_of(merge_request) }, 'userPermissions { readMergeRequest }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_merge_request do
        let(:skipped_data_path) { %i[merge_request user_permissions read_merge_request] }
      end
    end

    context 'when querying a note' do
      let_it_be(:note) { create(:note_on_issue, project: project) }

      let(:query) { graphql_query_for(:note, { id: global_id_of(note) }, 'userPermissions { readNote }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_note, :read_work_item] do
        let(:skipped_data_path) { %i[note user_permissions read_note] }
      end
    end

    context 'when querying a work item' do
      let_it_be(:work_item) { create(:work_item, project: project) }

      let(:query) { graphql_query_for(:work_item, { id: global_id_of(work_item) }, 'userPermissions { readWorkItem }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_work_item do
        let(:skipped_data_path) { %i[work_item user_permissions read_work_item] }
      end
    end

    context 'when querying a saved view' do
      let_it_be(:saved_view) { create(:saved_view, namespace: group, author: user, private: false) }

      let(:boundary_object) { group }
      let(:query) do
        graphql_query_for(:namespace, { full_path: group.full_path },
          'savedViews { nodes { userPermissions { readSavedView } } }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_work_item_saved_view] do
        let(:skipped_data_path) { %i[namespace saved_views nodes user_permissions read_saved_view] }
      end
    end
  end

  describe 'counts by state' do
    let_it_be(:issue) { create(:issue, project: project) }

    context 'when querying the issue status counts of a project' do
      let(:boundary_object) { project }
      let(:query) { graphql_query_for(:project, { full_path: project.full_path }, 'issueStatusCounts { all }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_issue] do
        let(:skipped_data_path) { %i[project issue_status_counts all] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { %i[project issue_status_counts] }
      end
    end

    context 'when querying the work item state counts of a project' do
      let(:boundary_object) { project }
      let(:query) { graphql_query_for(:project, { full_path: project.full_path }, 'workItemStateCounts { all }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_project, :read_work_item] do
        let(:skipped_data_path) { %i[project work_item_state_counts all] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { %i[project work_item_state_counts] }
      end
    end

    context 'when querying the work item state counts of a group' do
      let(:boundary_object) { group }
      let(:query) { graphql_query_for(:group, { full_path: group.full_path }, 'workItemStateCounts { all }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_work_item] do
        let(:skipped_data_path) { %i[group work_item_state_counts all] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group] }
        let(:field_data_path) { %i[group work_item_state_counts] }
      end
    end

    context 'when querying the work item state counts of a namespace' do
      let(:boundary_object) { group }
      let(:query) { graphql_query_for(:namespace, { full_path: group.full_path }, 'workItemStateCounts { all }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_namespace, :read_work_item] do
        let(:skipped_data_path) { %i[namespace work_item_state_counts all] }
      end
    end
  end

  describe 'task completion status' do
    let(:boundary_object) { project }

    context 'when querying an issue' do
      let_it_be(:issue) { create(:issue, project: project, description: "- [x] one\n- [ ] two") }

      let(:query) { graphql_query_for(:issue, { id: global_id_of(issue) }, 'taskCompletionStatus { count }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_issue, :read_work_item] do
        let(:skipped_data_path) { %i[issue task_completion_status count] }
      end
    end

    context 'when querying a merge request' do
      let_it_be(:merge_request) do
        create(:merge_request, source_project: project, description: "- [x] one\n- [ ] two")
      end

      let(:query) do
        graphql_query_for(:merge_request, { id: global_id_of(merge_request) }, 'taskCompletionStatus { count }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_merge_request do
        let(:skipped_data_path) { %i[merge_request task_completion_status count] }
      end

      context 'when the granular token authorizes work items but not the merge request' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
            permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_work_item).name])
        end

        it 'does not return the merge request', :aggregate_failures do
          request

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:merge_request)).to be_nil
        end
      end
    end
  end

  describe 'emoji reactions' do
    let(:boundary_object) { project }

    context 'when querying a merge request' do
      let_it_be(:merge_request) { create(:merge_request, source_project: project) }
      let_it_be(:award_emoji) { create(:award_emoji, awardable: merge_request, user: user) }

      let(:query) do
        graphql_query_for(:merge_request, { id: global_id_of(merge_request) }, 'awardEmoji { nodes { name } }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_merge_request, :read_work_item] do
        let(:skipped_data_path) { %i[merge_request award_emoji nodes name] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_merge_request do
        let(:parent_data_path) { %i[merge_request] }
        let(:field_data_path) { %i[merge_request award_emoji] }
      end
    end

    context 'when querying a note' do
      let_it_be_with_reload(:note) { create(:note_on_merge_request, project: project) }
      let_it_be(:award_emoji) { create(:award_emoji, awardable: note, user: user) }

      let(:query) { graphql_query_for(:note, { id: global_id_of(note) }, 'awardEmoji { nodes { name } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_note, :read_work_item] do
        let(:skipped_data_path) { %i[note award_emoji nodes name] }
      end
    end
  end

  describe 'system note metadata' do
    let_it_be(:issue) { create(:issue, project: project) }
    let_it_be(:note) { create(:note, :system, noteable: issue, project: project) }
    let_it_be(:description_version) { create(:description_version, issue: issue, description: 'old') }

    let(:boundary_object) { project }
    let(:query) do
      graphql_query_for(:note, { id: global_id_of(note) },
        'systemNoteMetadata { action descriptionVersion { description } }')
    end

    before_all do
      create(:system_note_metadata, note: note, action: 'description', description_version: description_version)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_note do
      let(:skipped_data_path) { %i[note system_note_metadata action] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_note do
      let(:skipped_data_path) { %i[note system_note_metadata description_version description] }
    end
  end

  describe 'CurrentUser.workItemPreferences' do
    let_it_be(:preference) do
      create(:work_item_user_preference, user: user, namespace: group, work_item_type: nil, sort: :created_asc)
    end

    let(:boundary_object) { :user }
    let(:query) do
      graphql_query_for(:current_user, {}, "workItemPreferences(namespacePath: \"#{group.full_path}\") { sort }")
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_user, :read_user_preference] do
      let(:skipped_data_path) { %i[current_user work_item_preferences sort] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_user do
      let(:parent_data_path) { %i[current_user] }
      let(:field_data_path) { %i[current_user work_item_preferences] }
    end
  end
end
