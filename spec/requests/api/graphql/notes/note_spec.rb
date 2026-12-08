# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.note(id)', feature_category: :team_planning do
  include GraphqlHelpers

  # The ai_workflows scope is only accepted for GraphQL requests in EE, so the awardEmoji
  # examples covering it live in ee/spec/requests/api/graphql/notes/note_spec.rb.

  let_it_be(:current_user) { create(:user) }
  let_it_be(:reporter_user) { create(:user) }
  let_it_be(:project) { create(:project, :private, reporters: reporter_user) }
  let_it_be(:issue, freeze: false) { create(:issue, project: project) }
  let_it_be(:note) { create(:note, noteable: issue, project: project) }
  let_it_be(:system_note) { create(:note, :system, noteable: issue, project: project) }

  let(:note_params) { { 'id' => global_id_of(note) } }
  let(:note_data) { graphql_data['note'] }
  let(:note_fields) { all_graphql_fields_for('Note'.classify) }

  let(:query) do
    graphql_query_for('note', note_params, note_fields)
  end

  it_behaves_like 'a working graphql query' do
    before do
      post_graphql(query, current_user: current_user)
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_note do
    let(:user) { reporter_user }
    let(:boundary_object) { project }
    let(:request) do
      post_graphql(graphql_query_for('note', { 'id' => global_id_of(note) }, 'id body'),
        token: { personal_access_token: pat })
    end
  end

  context 'when the user does not have access to read the note' do
    it 'returns nil' do
      post_graphql(query, current_user: current_user)

      expect(note_data).to be_nil
    end

    context 'when it is a system note' do
      let(:note_params) { { 'id' => global_id_of(system_note) } }

      it 'returns nil' do
        post_graphql(query, current_user: current_user)

        expect(note_data).to be_nil
      end
    end
  end

  context 'when the user has access to read the note' do
    before_all do
      project.add_guest(current_user)
    end

    it 'returns note' do
      post_graphql(query, current_user: current_user)

      expect(note_data['id']).to eq(global_id_of(note).to_s)
      expect(note_data['noteableType']).to eq(note.noteable_type)
      expect(note_data['noteableId']).to eq(note.noteable_id)
    end

    context 'when it is a system note' do
      let(:note_params) { { 'id' => global_id_of(system_note) } }

      it 'returns note' do
        post_graphql(query, current_user: current_user)

        expect(note_data['id']).to eq(global_id_of(system_note).to_s)
      end

      context 'with issue_email_participants action' do
        let_it_be(:email) { 'user@example.com' }
        let_it_be(:note_text) { "added #{email}" }
        let_it_be(:issue_email_participants_system_note) do
          create(:note, :system, project: project, noteable: issue, author: create(:support_bot), note: note_text)
        end

        let_it_be(:system_note_metadata) do
          create(:system_note_metadata, note: issue_email_participants_system_note, action: :issue_email_participants)
        end

        let(:obfuscated_email) { 'us*****@e*****.c**' }
        let(:note_params) { { 'id' => global_id_of(issue_email_participants_system_note) } }

        it 'returns obfuscated email' do
          post_graphql(query, current_user: current_user)

          expect(note_data['id']).to eq(global_id_of(issue_email_participants_system_note).to_s)
          expect(note_data['body']).to include(obfuscated_email)
          expect(note_data['bodyHtml']).to include(obfuscated_email)
          expect(note_data['bodyFirstLineHtml']).to include(obfuscated_email)
        end

        context 'when user has at least the reporter role in project' do
          it 'returns email' do
            post_graphql(query, current_user: reporter_user)

            expect(note_data['id']).to eq(global_id_of(issue_email_participants_system_note).to_s)
            expect(note_data['body']).to include(email)
            expect(note_data['bodyHtml']).to include(email)
            expect(note_data['bodyFirstLineHtml']).to include(email)
          end
        end
      end
    end

    context 'and notes widget is not available' do
      before do
        stub_all_work_item_widgets(notes: false)
      end

      it 'returns nil' do
        post_graphql(query, current_user: current_user)

        expect(note_data).to be_nil
      end
    end

    context 'when note is internal' do
      let_it_be(:note) { create(:note, :confidential, noteable: issue, project: project) }

      it 'returns nil' do
        post_graphql(query, current_user: current_user)

        expect(note_data).to be_nil
      end

      context 'and user can read confidential notes' do
        let_it_be(:developer) { create(:user) }

        before do
          project.add_developer(developer)
        end

        it 'returns note' do
          post_graphql(query, current_user: developer)

          expect(note_data['id']).to eq(global_id_of(note).to_s)
        end
      end
    end

    context 'when the discussion has more notes with award emoji' do
      let_it_be(:discussion_note) { create(:discussion_note_on_issue, noteable: issue, project: project) }

      let(:note_params) { { 'id' => global_id_of(discussion_note) } }
      let(:note_fields) do
        'discussion { notes { nodes { id awardEmoji(first: 100) { nodes { name user { id } } } } } }'
      end

      def award_names
        notes = graphql_data.dig('note', 'discussion', 'notes', 'nodes')
        notes.flat_map { |n| n.dig('awardEmoji', 'nodes') }.pluck('name')
      end

      def add_reply_with_award
        reply = create(:discussion_note_on_issue, noteable: issue, project: project,
          discussion_id: discussion_note.discussion_id)
        create(:award_emoji, :upvote, awardable: reply)
      end

      before do
        add_reply_with_award
        post_graphql(query, current_user: current_user)
      end

      it 'returns award emoji for every note without a query for each note' do
        control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }
        expect(award_names).to eq(%w[thumbsup])

        3.times { add_reply_with_award }

        expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
        expect(award_names).to eq(%w[thumbsup] * 4)
      end
    end
  end
end
