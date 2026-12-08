# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting incident timeline events', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:private_project) { create(:project, :private) }
  let_it_be(:issue) { create(:issue, project: private_project) }
  let_it_be(:current_user) { create(:user, guest_of: project) }
  let_it_be(:updated_by_user) { create(:user) }
  let_it_be(:incident) { create(:incident, project: project) }
  let_it_be(:another_incident) { create(:incident, project: project) }
  let_it_be(:promoted_from_note) { create(:note, project: project, noteable: incident) }
  let_it_be(:issue_url) { ::Gitlab::UrlBuilder.instance.issue_url(issue) }
  let_it_be(:issue_ref) { "#{private_project.full_path}##{issue.iid}" }
  let_it_be(:issue_link) { %(<a href="#{issue_url}">#{issue_url}</a>) }

  let_it_be(:timeline_event) do
    create(
      :incident_management_timeline_event,
      incident: incident,
      project: project,
      updated_by_user: updated_by_user,
      promoted_from_note: promoted_from_note,
      note: "Referencing #{issue.to_reference(full: true)} - Full URL #{issue_url}"
    )
  end

  let_it_be(:second_timeline_event) do
    create(:incident_management_timeline_event, incident: incident, project: project)
  end

  let_it_be(:another_timeline_event) do
    create(:incident_management_timeline_event, incident: another_incident, project: project)
  end

  let(:params) { { incident_id: incident.to_global_id.to_s } }

  let(:timeline_event_fields) do
    <<~QUERY
      nodes {
        id
        author { id username }
        updatedByUser { id username }
        incident { id title }
        note
        noteHtml
        promotedFromNote { id body }
        timelineEventTags { nodes { name } }
        editable
        action
        occurredAt
        createdAt
        updatedAt
      }
    QUERY
  end

  let(:query) do
    graphql_query_for(
      'project',
      { 'fullPath' => project.full_path },
      query_graphql_field('incidentManagementTimelineEvents', params, timeline_event_fields)
    )
  end

  let(:timeline_events) do
    graphql_data.dig('project', 'incidentManagementTimelineEvents', 'nodes')
  end

  before do
    stub_feature_flags(hide_incident_management_features: false)
    post_graphql(query, current_user: current_user)
  end

  it_behaves_like 'a working graphql query'

  it 'returns the correct number of timeline events' do
    expect(timeline_events.count).to eq(2)
  end

  it 'returns the correct properties of the incident timeline events' do
    expect(timeline_events.first).to include(
      'author' => {
        'id' => timeline_event.author.to_global_id.to_s,
        'username' => timeline_event.author.username
      },
      'updatedByUser' => {
        'id' => updated_by_user.to_global_id.to_s,
        'username' => updated_by_user.username
      },
      'incident' => {
        'id' => incident.to_global_id.to_s,
        'title' => incident.title
      },
      'note' => timeline_event.note,
      'noteHtml' => "<p>Referencing #{issue_ref} - Full URL #{issue_link}</p>",
      'promotedFromNote' => {
        'id' => promoted_from_note.to_global_id.to_s,
        'body' => promoted_from_note.note
      },
      'timelineEventTags' => { 'nodes' => [] },
      'editable' => true,
      'action' => timeline_event.action,
      'occurredAt' => timeline_event.occurred_at.iso8601,
      'createdAt' => timeline_event.created_at.iso8601,
      'updatedAt' => timeline_event.updated_at.iso8601
    )
  end

  context 'when timelineEvent tags are linked' do
    let_it_be(:tag1) { create(:incident_management_timeline_event_tag, project: project, name: 'Tag 1') }
    let_it_be(:tag2) { create(:incident_management_timeline_event_tag, project: project, name: 'Tag 2') }
    let_it_be(:timeline_event_tag_link) do
      create(:incident_management_timeline_event_tag_link,
        timeline_event: timeline_event,
        timeline_event_tag: tag1)
    end

    it_behaves_like 'a working graphql query'

    it 'returns the set tags' do
      expect(timeline_events.first['timelineEventTags']['nodes'].first['name']).to eq(tag1.name)
    end

    context 'when different timeline events are loaded' do
      it 'avoids N+1 queries' do
        control = ActiveRecord::QueryRecorder.new do
          post_graphql(query, current_user: current_user)
        end

        new_event = create(:incident_management_timeline_event,
          incident: incident,
          project: project,
          updated_by_user: updated_by_user,
          promoted_from_note: promoted_from_note,
          note: "Referencing #{issue.to_reference(full: true)} - Full URL #{issue_url}"
        )

        create(:incident_management_timeline_event_tag_link,
          timeline_event: new_event,
          timeline_event_tag: tag2
        )

        expect(incident.incident_management_timeline_events.length).to eq(3)
        expect(post_graphql(query, current_user: current_user)).not_to exceed_query_limit(control)
        expect(timeline_events.count).to eq(3)
      end
    end
  end

  context 'when filtering by id' do
    let(:params) { { incident_id: incident.to_global_id.to_s, id: timeline_event.to_global_id.to_s } }

    let(:query) do
      graphql_query_for(
        'project',
        { 'fullPath' => project.full_path },
        query_graphql_field('incidentManagementTimelineEvent', params, 'id occurredAt')
      )
    end

    it_behaves_like 'a working graphql query'

    it 'returns a single timeline event', :aggregate_failures do
      single_timeline_event = graphql_data.dig('project', 'incidentManagementTimelineEvent')

      expect(single_timeline_event).to include(
        'id' => timeline_event.to_global_id.to_s,
        'occurredAt' => timeline_event.occurred_at.iso8601
      )
    end
  end

  context 'when authenticated with a granular personal access token' do
    let_it_be(:tag) { create(:incident_management_timeline_event_tag, project: project, name: 'Start time') }
    let_it_be(:tag_link) do
      create(:incident_management_timeline_event_tag_link, timeline_event: timeline_event, timeline_event_tag: tag)
    end

    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:pat) do
      create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
        end)
    end

    context 'when reading timeline events' do
      let(:timeline_event_fields) { 'nodes { id timelineEventTags { nodes { name } } }' }

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_timeline_event]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { %i[project incident_management_timeline_events] }
      end

      context 'with read_project and read_timeline_event' do
        let(:permissions) { [:read_project, :read_timeline_event] }

        it 'returns the timeline events with their tags', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:project, :incident_management_timeline_events, :nodes, :id))
            .to contain_exactly(timeline_event.to_global_id.to_s, second_timeline_event.to_global_id.to_s)
          expect(graphql_data_at(:project, :incident_management_timeline_events, :nodes, 0, :timeline_event_tags,
            :nodes, :name)).to contain_exactly(tag.name)
        end

        it 'avoids N+1 queries' do
          post_graphql(query, token: { personal_access_token: pat })

          control = ActiveRecord::QueryRecorder.new { post_graphql(query, token: { personal_access_token: pat }) }

          event = create(:incident_management_timeline_event, incident: incident, project: project)
          create(:incident_management_timeline_event_tag_link, timeline_event: event, timeline_event_tag: tag)

          expect { post_graphql(query, token: { personal_access_token: pat }) }.not_to exceed_query_limit(control)
        end
      end
    end

    context 'when reading timeline event tags' do
      let(:query) do
        graphql_query_for(
          'project',
          { 'fullPath' => project.full_path },
          query_graphql_field('incidentManagementTimelineEventTags', {}, 'id name')
        )
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_timeline_event_tag]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
        let(:parent_data_path) { %i[project] }
        let(:field_data_path) { [:project, :incident_management_timeline_event_tags, 0] }
      end

      context 'with read_project and read_timeline_event_tag' do
        let(:permissions) { [:read_project, :read_timeline_event_tag] }

        it 'returns the tags', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:project, :incident_management_timeline_event_tags, :id))
            .to contain_exactly(tag.to_global_id.to_s)
        end
      end
    end
  end
end
