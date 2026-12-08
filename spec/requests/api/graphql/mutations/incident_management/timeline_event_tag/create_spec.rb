# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating a timeline event tag', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project) }
  let_it_be(:name) { 'Test tag 1' }

  let(:input) { { project_path: project.full_path, name: name } }
  let(:mutation) do
    graphql_mutation(:timeline_event_tag_create, input) do
      <<~QL
        clientMutationId
        errors
        timelineEventTag {
          id
          name
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:timeline_event_tag_create) }

  context 'when user has permissions to create timeline event tag' do
    before do
      project.add_maintainer(user)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:create_timeline_event_tag, :read_timeline_event_tag] do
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

      context 'with create_timeline_event_tag and read_timeline_event_tag' do
        let(:permissions) { [:create_timeline_event_tag, :read_timeline_event_tag] }

        it 'returns the created tag', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(mutation_response.dig('timelineEventTag', 'name')).to eq(name)
        end
      end

      context 'with only create_timeline_event_tag' do
        let(:permissions) { [:create_timeline_event_tag] }

        it 'creates the tag without returning it', :aggregate_failures do
          expect { request }.to change { project.incident_management_timeline_event_tags.count }.by(1)

          expect_graphql_errors_to_be_empty
          expect(mutation_response['timelineEventTag']).to be_nil
        end
      end
    end

    it 'creates timeline event tag', :aggregate_failures do
      post_graphql_mutation(mutation, current_user: user)

      timeline_event_tag_response = mutation_response['timelineEventTag']

      expect(response).to have_gitlab_http_status(:success)
      expect(timeline_event_tag_response).to include(
        'name' => name
      )
    end
  end

  context 'when user does not have permissions to create timeline event tag' do
    where(:role) { %i[guest planner reporter developer] }

    with_them do
      before do
        project.add_member(user, role)
      end

      it 'raises error' do
        post_graphql_mutation(mutation, current_user: user)

        expect(mutation_response).to be_nil
        expect_graphql_errors_to_include(Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR)
      end
    end
  end

  context 'when user is an owner' do
    let_it_be(:project) { create(:project, owners: user) }

    it 'creates timeline event tag' do
      post_graphql_mutation(mutation, current_user: user)

      expect(mutation_response['timelineEventTag']).to include('name' => name)
    end
  end
end
