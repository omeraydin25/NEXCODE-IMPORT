# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Commit discussions Integration (REST fixtures)', type: :request, feature_category: :source_code_management do
  include JavaScriptFixturesHelpers
  include RepoHelpers

  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:user) { create(:user, :with_namespace, developer_of: project) }
  let_it_be(:commit_id) { sample_commit.id }

  let_it_be(:task_markdown) { "\n- [ ] Task 1\n" }
  let_it_be(:edited_note_text) { '+1 Awesome!' }

  # Not frozen: creating `award` bumps the note's `updated_at`.
  let_it_be_with_reload(:note) do
    create(:note_on_commit, project: project, commit_id: commit_id, note: 'XML attached', author: user)
  end

  # Another user's reaction, so the signed-in user's click adds a vote instead of removing one.
  let_it_be(:award) { create(:award_emoji, :upvote, awardable: note) }

  let_it_be(:first_task_note) do
    create(:note_on_commit, project: project, commit_id: commit_id, note: task_markdown, author: user)
  end

  let_it_be(:second_task_note) do
    create(:note_on_commit, project: project, commit_id: commit_id, note: task_markdown, author: user)
  end

  before do
    sign_in(user)
  end

  it 'commit_discussions/integration/discussions.json' do
    get discussions_project_commit_path(project, commit_id, format: :json)

    expect(response).to have_gitlab_http_status(:ok)
    expect(json_response['discussions'].flat_map { |discussion| discussion['notes'] })
      .to contain_exactly(
        recorded_note(note).and(a_hash_including('award_emoji' => [a_hash_including('name' => award.name)])),
        recorded_task_note(first_task_note),
        recorded_task_note(second_task_note)
      )
  end

  # The `data-app-data` the commit page renders on `[data-rapid-diffs]`, which the
  # timeline reads its permissions and endpoints from.
  describe 'commit app data' do
    let(:response) do
      get project_commit_path(project, commit_id)

      Nokogiri::HTML(integration_session.response.body).at_css('[data-rapid-diffs]')['data-app-data']
    end

    it 'commit_discussions/integration/app_data.json' do
      expect(Gitlab::Json::SafeParser.parse(response)).to include(
        'discussions_endpoint', 'preview_markdown_endpoint', 'report_abuse_path',
        'user_permissions' => a_hash_including('can_create_note' => true)
      )
    end
  end

  # What the timeline's edit form sends: `store.saveNote` in commit_discussions_store.js.
  it 'commit_discussions/integration/update_note.json' do
    put project_note_path(project, note),
      params: { rapid_diffs: true, note: { note: edited_note_text } },
      as: :json

    expect(response).to have_gitlab_http_status(:ok)
    expect(json_response['note']).to include('id' => note.id.to_s, 'note' => edited_note_text)
  end

  # What `TaskList` sends when a checkbox is toggled: the whole note with the box checked.
  it 'commit_discussions/integration/toggle_task_on_first_task_note.json' do
    toggle_task(first_task_note)

    expect(json_response).to include('id' => first_task_note.id, 'note' => include('- [x] Task 1'))
  end

  it 'commit_discussions/integration/toggle_task_on_second_task_note.json' do
    toggle_task(second_task_note)

    expect(json_response).to include('id' => second_task_note.id, 'note' => include('- [x] Task 1'))
  end

  private

  def toggle_task(task_note)
    patch project_note_path(project, task_note),
      params: { note: { note: task_markdown.sub('[ ]', '[x]') } },
      as: :json

    expect(response).to have_gitlab_http_status(:ok)
  end

  # The fields the commit timeline specs read. A shape change fails here instead of
  # passing the Jest specs against a stale fixture.
  def recorded_note(note)
    a_hash_including(
      'id' => note.id.to_s,
      'path' => project_note_path(project, note),
      'toggle_award_path' => toggle_award_emoji_project_note_path(project, note),
      'author' => a_hash_including('id' => user.id),
      'current_user' => a_hash_including('can_edit' => true)
    )
  end

  def recorded_task_note(note)
    recorded_note(note).and(a_hash_including('note_html' => include('task-list-item-checkbox')))
  end
end
