# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::NotesController, feature_category: :duo_agent_platform do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :public, group: group) }
  let_it_be(:issue) { create(:issue, project: project) }

  describe '#index' do
    def get_notes(**params)
      get project_noteable_notes_path(project, target_type: 'issue', target_id: issue.id, format: :json, **params),
        headers: { 'X-Last-Fetched-At': 0 }
    end

    def create_duo_linked_note
      note = create(:note_on_issue, project: project, noteable: issue)
      workflow = create(:duo_workflows_workflow, project: project)
      create(:note_duo_metadata, note: note, workflow_id: workflow.id, namespace: group)
      Ai::DuoWorkflows::WorkflowNote.ensure_link(workflow: workflow, artifact: note, link_type: :created)
    end

    it 'does not execute N+1 queries on Duo note associations' do
      create_duo_linked_note
      get_notes

      create_duo_linked_note

      control = ActiveRecord::QueryRecorder.new { get_notes }

      create_duo_linked_note

      expect { get_notes }.not_to exceed_query_limit(control)
    end

    context 'when notes are rendered as HTML' do
      it 'does not preload Duo note associations', :aggregate_failures do
        create_duo_linked_note

        recorder = ActiveRecord::QueryRecorder.new { get_notes(html: true) }

        expect(response).to have_gitlab_http_status(:ok)
        expect(recorder).not_to exceed_query_limit(0).for_model(Notes::NoteDuoMetadata)
        expect(recorder).not_to exceed_query_limit(0).for_model(Ai::DuoWorkflows::WorkflowNote)
      end
    end
  end
end
