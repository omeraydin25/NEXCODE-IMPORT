# frozen_string_literal: true

require 'spec_helper'
require 'mime/types'

RSpec.describe API::Commits, feature_category: :source_code_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user, path: 'my.project') }
  let_it_be(:guest) { create(:user, guest_of: project) }

  let(:branch_with_dot) { project.repository.find_branch('ends-with.json') }
  let(:branch_with_slash) { project.repository.find_branch('improve/awesome') }
  let(:project_id) { project.id }
  let(:current_user) { nil }

  before do
    project.add_maintainer(user)
  end

  describe 'GET /projects/:id/repository/commits/:sha/comments' do
    let(:commit) { project.repository.commit }
    let(:commit_id) { commit.id }
    let(:route) { "/projects/#{project_id}/repository/commits/#{commit_id}/comments" }

    shared_examples_for 'ref comments' do
      context 'when ref exists' do
        before do
          create(:note_on_commit, author: user, project: project, commit_id: commit.id, note: 'a comment on a commit')
          create(:note_on_commit, author: user, project: project, commit_id: commit.id, note: 'another comment on a commit')
        end

        it 'returns the diff of the selected commit' do
          get api(route, current_user)

          expect(response).to have_gitlab_http_status(:ok)
          expect(response).to match_response_schema('public_api/v4/commit_notes')
          expect(json_response.size).to eq(2)
          expect(json_response.first['note']).to eq('a comment on a commit')
          expect(json_response.first['author']['id']).to eq(user.id)
        end
      end

      context 'when ref does not exist' do
        let(:commit_id) { 'unknown' }

        it_behaves_like '404 response' do
          let(:request) { get api(route, current_user) }
          let(:message) { '404 Commit Not Found' }
        end
      end

      context 'when repository is disabled' do
        let(:project) { create(:project, :repository, creator: user, path: 'my.project') }

        include_context 'disabled repository'

        it_behaves_like '404 response' do
          let(:request) { get api(route, current_user) }
        end
      end
    end

    it_behaves_like 'authorizing granular token permissions', :read_commit_comment do
      let(:boundary_object) { project }
      let(:request) do
        get api(route, personal_access_token: pat)
      end
    end

    context 'when unauthenticated', 'and project is public' do
      let_it_be(:project) { create(:project, :public, :repository) }

      it_behaves_like 'ref comments'

      context 'when a system note references a confidential issue' do
        let_it_be(:confidential_issue) { create(:issue, :confidential, project: project) }

        it 'filters out the system note', :aggregate_failures do
          create(:note_on_commit, :system, project: project, commit_id: commit.id,
            note: "mentioned in issue #{confidential_issue.to_reference(project)}")

          get api(route)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to be_empty
        end
      end
    end

    context 'when unauthenticated', 'and project is private' do
      it_behaves_like '404 response' do
        let(:request) { get api(route) }
        let(:message) { '404 Project Not Found' }
      end
    end

    context 'when authenticated', 'as a maintainer' do
      let(:current_user) { user }

      it_behaves_like 'ref comments'

      context 'when branch contains a dot' do
        let(:commit) { project.repository.commit(branch_with_dot.name) }
        let(:commit_id) { branch_with_dot.name }

        it_behaves_like 'ref comments'
      end

      context 'when branch contains a slash' do
        let(:commit) { project.repository.commit(branch_with_slash.name) }
        let(:commit_id) { branch_with_slash.name }

        it_behaves_like '404 response' do
          let(:request) { get api(route, current_user) }
        end
      end

      context 'when branch contains an escaped slash' do
        let(:commit) { project.repository.commit(branch_with_slash.name) }
        let(:commit_id) { CGI.escape(branch_with_slash.name) }

        it_behaves_like 'ref comments'
      end

      context 'requesting with the escaped project full path' do
        let(:project_id) { CGI.escape(project.full_path) }

        it_behaves_like 'ref comments'

        context 'when branch contains a dot' do
          let(:commit) { project.repository.commit(branch_with_dot.name) }
          let(:commit_id) { branch_with_dot.name }

          it_behaves_like 'ref comments'
        end
      end

      context 'multiple notes' do
        let!(:note) { create(:diff_note_on_commit, project: project) }
        let(:commit) { note.commit }
        let(:commit_id) { note.commit_id }

        it 'are returned without N + 1' do
          get api(route, current_user) # warm up the cache

          control = ActiveRecord::QueryRecorder.new { get api(route, current_user) }

          create(:diff_note_on_commit, project: project, author: create(:user))

          result = ActiveRecord::QueryRecorder.new { get api(route, current_user) }

          notes_query = /SELECT "note_diff_files".*/
          authors_query = /SELECT "users".*/

          aggregate_failures "preloads authors and notes_diff_files" do
            expect(result.occurrences_starting_with(authors_query).count)
              .to eq(control.occurrences_starting_with(authors_query).count)
            expect(result.occurrences_starting_with(notes_query).count)
              .to eq(control.occurrences_starting_with(notes_query).count)
          end
        end
      end
    end

    context 'when the commit is present on two projects' do
      let(:forked_project) { create(:project, :repository, creator: guest, namespace: guest.namespace) }
      let!(:forked_project_note) { create(:note_on_commit, author: guest, project: forked_project, commit_id: forked_project.repository.commit.id, note: 'a comment on a commit for fork') }
      let(:project_id) { forked_project.id }
      let(:commit_id) { forked_project.repository.commit.id }

      it 'returns the comments for the target project' do
        get api(route, guest)

        expect(response).to have_gitlab_http_status(:ok)
        expect(response).to match_response_schema('public_api/v4/commit_notes')
        expect(json_response.size).to eq(1)
        expect(json_response.first['note']).to eq('a comment on a commit for fork')
        expect(json_response.first['author']['id']).to eq(guest.id)
      end
    end

    context 'with cross-reference system note from a private project' do
      let_it_be(:public_project) { create(:project, :public, :repository) }
      let_it_be(:private_project) { create(:project, :private) }
      let_it_be(:private_issue) { create(:issue, project: private_project) }
      let(:commit) { public_project.repository.commit }

      let(:project_id) { public_project.id }
      let(:commit_id) { commit.id }

      before do
        create(:note_on_commit, :system,
          project: public_project,
          commit_id: commit.id,
          note: "mentioned in #{private_issue.to_reference(public_project)}")
      end

      it 'excludes the system note for unauthenticated users' do
        get api(route)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to be_empty
      end

      it 'excludes the system note for users without access to the private project' do
        other_user = create(:user)
        get api(route, other_user)

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response).to be_empty
      end

      context 'when the user has access to the private project' do
        before do
          private_project.add_guest(user)
        end

        it 'includes the system note' do
          get api(route, user)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.size).to eq(1)
          expect(json_response.first['note']).to include(private_issue.to_reference(public_project))
        end
      end

      context 'when there is also a regular comment' do
        before do
          create(:note_on_commit,
            project: public_project,
            commit_id: commit.id,
            note: "a normal comment")
        end

        it 'returns only the regular comment and excludes the private cross-reference' do
          get api(route)

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.size).to eq(1)
          expect(json_response.first['note']).to eq("a normal comment")
        end
      end
    end
  end

  describe 'POST /projects/:id/repository/commits/:sha/comments' do
    let(:project) { create(:project, :repository, :private) }
    let(:commit) { project.repository.commit }
    let(:commit_id) { commit.id }
    let(:note) { 'My comment' }
    let(:route) { "/projects/#{project_id}/repository/commits/#{commit_id}/comments" }

    shared_examples_for 'ref new comment' do
      context 'when ref exists' do
        it 'creates the comment' do
          post api(route, current_user), params: { note: note }

          expect(response).to have_gitlab_http_status(:created)
          expect(response).to match_response_schema('public_api/v4/commit_note')
          expect(json_response['note']).to eq('My comment')
          expect(json_response['path']).to be_nil
          expect(json_response['line']).to be_nil
          expect(json_response['line_type']).to be_nil
        end
      end

      context 'when repository is disabled' do
        let(:project) { create(:project, :repository, creator: user, path: 'my.project') }

        include_context 'disabled repository'

        it_behaves_like '404 response' do
          let(:request) { post api(route, current_user), params: { note: 'My comment' } }
        end
      end
    end

    context 'when unauthenticated', 'and project is public' do
      let_it_be(:project) { create(:project, :public, :repository) }

      it_behaves_like '401 response' do
        let(:request) { post api(route), params: { note: 'My comment' } }
      end

      it 'does not charge the notes_create rate limit' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)

        post api(route), params: { note: 'My comment' }
      end
    end

    context 'when unauthenticated', 'and project is private' do
      it_behaves_like '404 response' do
        let(:request) { post api(route), params: { note: 'My comment' } }
        let(:message) { '404 Project Not Found' }
      end
    end

    context 'when authenticated', 'as an owner' do
      let(:current_user) { user }

      it_behaves_like 'ref new comment'

      it_behaves_like 'rate limited endpoint', rate_limit_key: :notes_create, use_second_scope: false do
        def request
          post api(route, current_user), params: { note: 'My comment' }
        end
      end

      it 'returns the inline comment' do
        path = project.repository.commit.raw_diffs.first.new_path
        post api(route, current_user), params: { note: 'My comment', path: path, line: 1, line_type: 'new' }

        expect(response).to have_gitlab_http_status(:created)
        expect(response).to match_response_schema('public_api/v4/commit_note')
        expect(json_response['note']).to eq('My comment')
        expect(json_response['path']).to eq(path)
        expect(json_response['line']).to eq(1)
        expect(json_response['line_type']).to eq('new')
      end

      it 'creates a tag with /tag quick action' do
        path = project.repository.commit.raw_diffs.first.new_path
        post api(route, current_user), params: { note: '/tag quick-action-tag-test some commit message', path: path, line: 1, line_type: 'new' }

        expect(response).to have_gitlab_http_status(:accepted)
        expect(json_response['commands_changes']).to be_present
        expect(json_response.dig('commands_changes', 'tag_message')).to eq('some commit message')
        expect(json_response.dig('commands_changes', 'tag_name')).to eq('quick-action-tag-test')
        expect(json_response['summary']).to eq(['Tagged this commit to quick-action-tag-test with "some commit message".'])
      end

      it 'correctly adds a note for the "old" line type' do
        commit    = project.repository.commit("markdown")
        commit_id = commit.id
        route     = "/projects/#{project_id}/repository/commits/#{commit_id}/comments"

        post api(route, current_user), params: {
          note: 'My comment',
          path: commit.raw_diffs.first.old_path,
          line: 4,
          line_type: 'old'
        }

        expect(response).to have_gitlab_http_status(:created)
        expect(response).to match_response_schema('public_api/v4/commit_note')
        expect(json_response['note']).to eq('My comment')
        expect(json_response['path']).to eq(commit.raw_diffs.first.old_path)
        expect(json_response['line']).to eq(4)
        expect(json_response['line_type']).to eq('old')
      end

      context 'when ref does not exist' do
        let(:commit_id) { 'unknown' }

        it_behaves_like '404 response' do
          let(:request) { post api(route, current_user), params: { note: 'My comment' } }
          let(:message) { '404 Commit Not Found' }
        end
      end

      it 'returns 400 if note is missing' do
        post api(route, current_user)

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      context 'when ref contains a dot' do
        let(:commit_id) { branch_with_dot.name }

        it_behaves_like 'ref new comment'
      end

      context 'when ref contains a slash' do
        let(:commit_id) { branch_with_slash.name }

        it_behaves_like '404 response' do
          let(:request) { post api(route, current_user), params: { note: 'My comment' } }
        end
      end

      context 'when ref contains an escaped slash' do
        let(:commit_id) { CGI.escape(branch_with_slash.name) }

        it_behaves_like 'ref new comment'
      end

      context 'requesting with the escaped project full path' do
        let(:project_id) { CGI.escape(project.full_path) }

        it_behaves_like 'ref new comment'

        context 'when ref contains a dot' do
          let(:commit_id) { branch_with_dot.name }

          it_behaves_like 'ref new comment'
        end
      end
    end

    it_behaves_like 'authorizing granular token permissions', :create_commit_comment do
      let(:boundary_object) { project }
      let(:request) do
        post api(route, personal_access_token: pat), params: { note: note }
      end
    end
  end
end
