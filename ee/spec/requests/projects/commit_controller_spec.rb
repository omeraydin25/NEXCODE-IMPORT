# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::CommitController, feature_category: :source_code_management do
  let_it_be(:project) { create(:project, :repository, :public, :in_group) }

  describe 'GET show' do
    let_it_be(:user) { create(:user, maintainer_of: project) }

    let(:commit) { project.commit('master') }

    before do
      sign_in(user)
    end

    it 'sets the ApplicationContext with an ai_resource key' do
      allow(Gitlab::ApplicationContext).to receive(:push).and_call_original
      expect(Gitlab::ApplicationContext).to receive(:push).with(ai_resource: commit.to_global_id).and_call_original

      get project_commit_path(project, commit.id)
    end
  end

  describe 'GET discussions' do
    let_it_be(:user) { create(:user, maintainer_of: project) }
    let_it_be(:commit) { project.commit(RepoHelpers.sample_commit.id) }
    let_it_be(:merge_request) { create(:merge_request, source_project: project) }

    before do
      sign_in(user)
    end

    def get_discussions(**params)
      get discussions_namespace_project_commit_path(
        namespace_id: project.namespace, project_id: project, id: commit.id, **params
      )
    end

    def link_to_duo_workflow(note)
      workflow = create(:duo_workflows_workflow, project: project)
      create(:note_duo_metadata, note: note, workflow_id: workflow.id, namespace: project.group)
      Ai::DuoWorkflows::WorkflowNote.ensure_link(workflow: workflow, artifact: note, link_type: :created)
    end

    def create_commit_note
      link_to_duo_workflow(create(:note_on_commit, project: project, commit_id: commit.id))
    end

    def create_commit_diff_note
      link_to_duo_workflow(create(:diff_note_on_commit, project: project, commit_id: commit.id))
    end

    def create_merge_request_commit_diff_note
      link_to_duo_workflow(
        create(:diff_note_on_merge_request,
          noteable: merge_request, project: project, commit_id: commit.id, diff_refs: commit.diff_refs)
      )
    end

    it 'avoids N+1 DB queries on Duo note associations of commit notes', :request_store do
      get_discussions

      create_commit_note
      control = ActiveRecord::QueryRecorder.new { get_discussions }

      create_commit_note

      expect { get_discussions }.not_to exceed_query_limit(control)
    end

    it 'avoids N+1 DB queries on Duo note associations of commit diff notes', :request_store do
      get_discussions

      create_commit_diff_note
      control = ActiveRecord::QueryRecorder.new { get_discussions }

      create_commit_diff_note

      expect { get_discussions }.not_to exceed_query_limit(control)
    end

    it 'avoids N+1 DB queries on Duo note associations of merge request commit diff notes', :request_store do
      get_discussions(merge_request_iid: merge_request.iid)

      create_merge_request_commit_diff_note
      control = ActiveRecord::QueryRecorder.new { get_discussions(merge_request_iid: merge_request.iid) }

      create_merge_request_commit_diff_note

      expect { get_discussions(merge_request_iid: merge_request.iid) }.not_to exceed_query_limit(control)
    end
  end

  describe 'signed commit verification' do
    context 'with SSH signature' do
      let(:commit) { project.commit('7b5160f9bb23a3d58a0accdbe89da13b96b1ece9') }

      context 'when the commit has been signed by a certificate' do
        def badge_content(rendered)
          page = Nokogiri::HTML.parse(rendered)
          badge = page.at('.signature-badge')

          [
            badge.attributes['data-title'].value,
            badge.attributes['data-content'].value
          ]
        end

        it 'renders verified badge' do
          create(:ssh_signature, commit_sha: commit.sha, project: project, verification_status: :verified_ca)

          get project_commit_url(project, commit)

          title, content = badge_content(response.body)

          expect(content).to include('SSH key fingerprint')
          expect(content).to include(commit.signature.key_fingerprint_sha256)

          expect(title).to include(
            'This commit was signed with a certificate issued by top-level group Certificate Authority (CA)'
          )
        end
      end
    end
  end
end
