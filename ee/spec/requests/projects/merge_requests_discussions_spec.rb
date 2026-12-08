# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'merge requests discussions', feature_category: :duo_agent_platform do
  describe 'GET /:namespace/:project/-/merge_requests/:iid/discussions' do
    let_it_be(:project) { create(:project, :repository, :public) }
    let_it_be(:user) { create(:user, developer_of: project) }
    let_it_be(:merge_request) { create(:merge_request_with_diffs, target_project: project, source_project: project) }

    before do
      login_as(user)
    end

    def send_request
      get discussions_namespace_project_merge_request_path(
        namespace_id: project.namespace, project_id: project, id: merge_request.iid
      )
    end

    def create_duo_reviewed_note
      note = create(:diff_note_on_merge_request, noteable: merge_request, project: merge_request.project)
      workflow = create(:duo_workflows_workflow, project: project)
      create(:duo_code_review_finding, note: note, merge_request: merge_request, workflow: workflow)
      Ai::DuoWorkflows::WorkflowNote.ensure_link(workflow: workflow, artifact: note, link_type: :created)
    end

    it 'avoids N+1 DB queries on Duo note associations', :request_store do
      create(:note, noteable: merge_request, project: project)
      create_duo_reviewed_note
      send_request

      control = ActiveRecord::QueryRecorder.new { send_request }

      create(:note, noteable: merge_request, project: project)
      create_duo_reviewed_note

      expect { send_request }.not_to exceed_query_limit(control)
    end
  end

  describe 'POST and DELETE /:namespace/:project/-/merge_requests/:iid/discussions/:id/resolve' do
    let_it_be(:project) { create(:project, :repository) }
    let_it_be(:user) { create(:user, developer_of: project) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }

    before do
      login_as(user)
    end

    def create_duo_reviewed_note(*traits, **attrs)
      note = create(:diff_note_on_merge_request, *traits, noteable: merge_request, project: project, **attrs)
      workflow = create(:duo_workflows_workflow, project: project)
      create(:duo_code_review_finding, note: note, merge_request: merge_request, workflow: workflow)
      Ai::DuoWorkflows::WorkflowNote.ensure_link(workflow: workflow, artifact: note, link_type: :created)

      note
    end

    def create_duo_reviewed_discussion(*traits, replies: 0)
      note = create_duo_reviewed_note(*traits)
      replies.times { create_duo_reviewed_note(*traits, in_reply_to: note) }

      note
    end

    def resolve(discussion_id)
      post resolve_namespace_project_discussion_path(
        namespace_id: project.namespace, project_id: project,
        noteable_type: 'merge_requests', noteable_id: merge_request, id: discussion_id
      )
    end

    def unresolve(discussion_id)
      delete resolve_namespace_project_discussion_path(
        namespace_id: project.namespace, project_id: project,
        noteable_type: 'merge_requests', noteable_id: merge_request, id: discussion_id
      )
    end

    it 'avoids N+1 DB queries on Duo note associations when resolving', :request_store, :aggregate_failures do
      warmup_note = create_duo_reviewed_discussion
      control_note = create_duo_reviewed_discussion
      note = create_duo_reviewed_discussion(replies: 2)
      create_duo_reviewed_note

      resolve(warmup_note.discussion_id)
      RequestStore.clear!

      control = ActiveRecord::QueryRecorder.new { resolve(control_note.discussion_id) }
      RequestStore.clear!

      expect { resolve(note.discussion_id) }.not_to exceed_query_limit(control)
      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'avoids N+1 DB queries on Duo note associations when unresolving', :request_store, :aggregate_failures do
      warmup_note = create_duo_reviewed_discussion(:resolved)
      control_note = create_duo_reviewed_discussion(:resolved)
      note = create_duo_reviewed_discussion(:resolved, replies: 2)

      unresolve(warmup_note.discussion_id)
      RequestStore.clear!

      control = ActiveRecord::QueryRecorder.new { unresolve(control_note.discussion_id) }
      RequestStore.clear!

      expect { unresolve(note.discussion_id) }.not_to exceed_query_limit(control)
      expect(response).to have_gitlab_http_status(:ok)
    end
  end
end
