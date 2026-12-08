# frozen_string_literal: true

require "spec_helper"

RSpec.describe 'Subscriptions::Notes::Deleted', feature_category: :team_planning do
  include GraphqlHelpers
  include Graphql::Subscriptions::Notes::Helper

  let_it_be(:guest) { create(:user) }
  let_it_be(:reporter) { create(:user) }
  let_it_be(:project) { create(:project) }
  let_it_be(:task) { create(:work_item, :task, project: project) }
  let_it_be_with_refind(:note) { create(:note, noteable: task, project: project, type: 'DiscussionNote') }
  let_it_be_with_refind(:reply_note) do
    create(:note, noteable: task, project: project, in_reply_to: note, discussion_id: note.discussion_id)
  end

  let(:current_user) { nil }
  let(:subscribe) { notes_subscription('workItemNoteDeleted', task, current_user) }
  let(:deleted_note) { graphql_dig_at(graphql_data(response[:result]), :workItemNoteDeleted) }

  before do
    stub_const('GitlabSchema', Graphql::Subscriptions::ActionCable::MockGitlabSchema)
    Graphql::Subscriptions::ActionCable::MockActionCable.clear_mocks
    project.add_guest(guest)
    project.add_reporter(reporter)
  end

  subject(:response) do
    subscription_response do
      note.destroy!
    end
  end

  context 'when user is unauthorized' do
    it 'does not receive any data' do
      expect(response).to be_nil
    end
  end

  context 'when user is authorized' do
    let(:current_user) { guest }

    it 'receives note id that is removed' do
      expect(deleted_note['id']).to eq(note.to_gid.to_s)
      expect(deleted_note['discussionId']).to eq(note.discussion.to_gid.to_s)
      expect(deleted_note['lastDiscussionNote']).to be false
    end

    context 'when last discussion note is deleted' do
      let_it_be_with_refind(:note) { create(:note, noteable: task, project: project, type: 'DiscussionNote') }

      it 'receives note id that is removed' do
        expect(deleted_note['id']).to eq(note.to_gid.to_s)
        expect(deleted_note['discussionId']).to eq(note.discussion.to_gid.to_s)
        expect(deleted_note['lastDiscussionNote']).to be true
      end
    end

    context 'when note is confidential' do
      let_it_be_with_refind(:note) do
        create(:note, :confidential, noteable: task, project: project, type: 'DiscussionNote')
      end

      it 'receives note id that is removed' do
        expect(deleted_note['id']).to eq(note.to_gid.to_s)
        expect(deleted_note['discussionId']).to eq(note.discussion.to_gid.to_s)
        expect(deleted_note['lastDiscussionNote']).to be true
      end
    end
  end

  context 'when authenticated with a granular personal access token' do
    let(:access_token) do
      create(:granular_pat, user: guest, boundary: ::Authz::Boundary.for(token_boundary),
        permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name])
    end

    let(:subscribe) { note_deleted_subscription_with_token(noteable, guest, access_token) }

    context 'when the note is on a project work item' do
      let(:token_boundary) { project }
      let(:noteable) { task }

      context 'with the read permission of the note' do
        let(:permission) { :read_note }

        it 'receives the id of the deleted note' do
          expect(deleted_note['id']).to eq(note.to_gid.to_s)
        end
      end

      context 'with only the read permission of the project' do
        let(:permission) { :read_project }

        it 'does not receive any data' do
          expect(response).to be_nil
        end
      end
    end

    context 'when the note is on a group work item', if: Gitlab.ee? do
      let_it_be(:group) { create(:group, :private, guests: guest) }
      let_it_be(:group_work_item) { create(:work_item, :group_level, namespace: group) }
      let_it_be_with_refind(:note) { create(:note, :on_group_work_item, noteable: group_work_item) }

      let(:token_boundary) { group }
      let(:noteable) { group_work_item }

      before do
        stub_licensed_features(epics: true)
      end

      context 'with the read permission of the note' do
        let(:permission) { :read_note }

        it 'receives the id of the deleted note' do
          expect(deleted_note['id']).to eq(note.to_gid.to_s)
        end
      end

      context 'with only the read permission of the group' do
        let(:permission) { :read_group }

        it 'does not receive any data' do
          expect(response).to be_nil
        end
      end
    end
  end

  def note_deleted_subscription_with_token(noteable, current_user, access_token)
    mock_channel = Graphql::Subscriptions::ActionCable::MockActionCable.get_mock_channel

    query = <<~SUBSCRIPTION
      subscription {
        workItemNoteDeleted(noteableId: "#{noteable.to_gid}") {
          id
        }
      }
    SUBSCRIPTION

    GitlabSchema.execute(query, context: { current_user: current_user, channel: mock_channel,
                                           access_token: access_token })

    mock_channel
  end
end
