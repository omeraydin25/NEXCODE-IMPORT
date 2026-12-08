# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Removing an incident timeline event', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, developers: user) }
  let_it_be(:incident) { create(:incident, project: project) }
  let_it_be(:timeline_event) { create(:incident_management_timeline_event, incident: incident, project: project) }

  let(:variables) { { id: timeline_event.to_global_id.to_s } }

  let(:mutation) do
    graphql_mutation(:timeline_event_destroy, variables) do
      <<~QL
        clientMutationId
        errors
        timelineEvent {
          id
          author { id username }
          incident { id title }
          note
          noteHtml
          editable
          action
          occurredAt
          createdAt
          updatedAt
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:timeline_event_destroy) }

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:delete_timeline_event, :read_timeline_event, :read_issue] do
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

    context 'with delete_timeline_event, read_timeline_event and read_issue' do
      let(:permissions) { [:delete_timeline_event, :read_timeline_event, :read_issue] }

      it 'returns the removed timeline event', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('timelineEvent', 'id')).to eq(timeline_event.to_global_id.to_s)
      end
    end

    context 'with only delete_timeline_event' do
      let(:permissions) { [:delete_timeline_event] }

      it 'removes the timeline event without returning it', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response['timelineEvent']).to be_nil
        expect { timeline_event.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end
  end

  it 'removes incident timeline event', :aggregate_failures do
    post_graphql_mutation(mutation, current_user: user)

    timeline_event_response = mutation_response['timelineEvent']

    expect(response).to have_gitlab_http_status(:success)
    expect(timeline_event_response).to include(
      'author' => {
        'id' => timeline_event.author.to_global_id.to_s,
        'username' => timeline_event.author.username
      },
      'incident' => {
        'id' => incident.to_global_id.to_s,
        'title' => incident.title
      },
      'note' => timeline_event.note,
      'noteHtml' => timeline_event.note_html,
      'editable' => true,
      'action' => timeline_event.action,
      'occurredAt' => timeline_event.occurred_at.iso8601,
      'createdAt' => timeline_event.created_at.iso8601,
      'updatedAt' => timeline_event.updated_at.iso8601
    )
    expect { timeline_event.reload }.to raise_error ActiveRecord::RecordNotFound
  end
end
