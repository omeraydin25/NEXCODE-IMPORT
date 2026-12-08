# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Promote an incident timeline event from a comment', feature_category: :incident_management do
  include GraphqlHelpers
  include NotesHelper

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, developers: user) }
  let_it_be(:incident) { create(:incident, project: project) }
  let_it_be(:comment) { create(:note, project: project, noteable: incident, note: 'a' * 281) }

  let(:input) { { note_id: comment.to_global_id.to_s } }
  let(:mutation) do
    graphql_mutation(:timeline_event_promote_from_note, input) do
      <<~QL
        clientMutationId
        errors
        timelineEvent {
          author { id username }
          incident { id title }
          promotedFromNote { id }
          note
          action
          editable
          occurredAt
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:timeline_event_promote_from_note) }

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:create_timeline_event, :read_timeline_event, :read_issue] do
    let(:boundary_object) { project }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'when authenticated with a granular personal access token' do
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
        end)
    end

    context 'with create_timeline_event, read_timeline_event and read_issue' do
      let(:permissions) { [:create_timeline_event, :read_timeline_event, :read_issue] }

      it 'returns the promoted timeline event', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('timelineEvent', 'action')).to eq('comment')
      end
    end

    context 'with only create_timeline_event' do
      let(:permissions) { [:create_timeline_event] }

      it 'promotes the note without returning the timeline event', :aggregate_failures do
        expect { request }.to change { incident.incident_management_timeline_events.count }.by(1)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['timelineEvent']).to be_nil
      end
    end
  end

  it 'creates incident timeline event from the note', :aggregate_failures do
    post_graphql_mutation(mutation, current_user: user)

    timeline_event_response = mutation_response['timelineEvent']

    expect(response).to have_gitlab_http_status(:success)
    expect(timeline_event_response).to include(
      'author' => {
        'id' => user.to_global_id.to_s,
        'username' => user.username
      },
      'incident' => {
        'id' => incident.to_global_id.to_s,
        'title' => incident.title
      },
      'promotedFromNote' => {
        'id' => comment.to_global_id.to_s
      },
      'note' => "@#{comment.author.username} [commented](#{noteable_note_url(comment)}): '#{comment.note}'",
      'action' => 'comment',
      'editable' => true,
      'occurredAt' => comment.created_at.iso8601
    )
  end
end
