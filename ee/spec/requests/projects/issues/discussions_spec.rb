# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'issue discussions', feature_category: :duo_agent_platform do
  describe 'GET /:namespace/:project/-/issues/:iid/discussions' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:user) { create(:user, maintainer_of: project) }
    let_it_be(:issue) { create(:issue, project: project) }

    before do
      sign_in(user)
    end

    def get_discussions
      get discussions_namespace_project_issue_path(
        namespace_id: project.namespace, project_id: project, id: issue.iid
      )
    end

    def create_duo_linked_note
      note = create(:note, project: project, noteable: issue)
      workflow = create(:duo_workflows_workflow, project: project)
      create(:note_duo_metadata, note: note, workflow_id: workflow.id, namespace: group)
      Ai::DuoWorkflows::WorkflowNote.ensure_link(workflow: workflow, artifact: note, link_type: :created)
    end

    it 'avoids N+1 DB queries on Duo note associations', :request_store do
      get_discussions

      create_duo_linked_note
      control = ActiveRecord::QueryRecorder.new { get_discussions }

      create_duo_linked_note

      expect { get_discussions }.not_to exceed_query_limit(control)
    end
  end
end
