# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Getting issuable resource links', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:incident) { create(:incident, project: project) }
  let_it_be(:issuable_resource_link_1) { create(:issuable_resource_link, issue: incident) }
  let_it_be(:issuable_resource_link_2) { create(:issuable_resource_link, issue: incident) }

  let(:params) { { incident_id: incident.to_global_id.to_s } }

  let(:issuable_resource_link_fields) do
    <<~QUERY
      nodes {
        id
        issue { id title }
        link
        linkType
        linkText
      }
    QUERY
  end

  let(:query) do
    graphql_query_for(
      'issue',
      { 'id' => global_id_of(incident) },
      query_graphql_field('issuableResourceLinks', params, issuable_resource_link_fields)
    )
  end

  let(:issuable_resource_links) do
    graphql_data.dig('issue', 'issuableResourceLinks', 'nodes')
  end

  context 'when feature is available' do
    before do
      stub_licensed_features(issuable_resource_links: true)
      project.add_reporter(current_user)
      post_graphql(query, current_user: current_user)
    end

    context 'when user has permissions' do
      it_behaves_like 'a working graphql query'

      it 'returns the correct number of resource links' do
        expect(issuable_resource_links.count).to eq(2)
      end

      it 'returns the correct properties of the resource links' do
        expect(issuable_resource_links.first).to include(
          'id' => issuable_resource_link_1.to_global_id.to_s,
          'issue' => {
            'id' => incident.to_global_id.to_s,
            'title' => incident.title
          },
          'link' => issuable_resource_link_1.link,
          'linkType' => issuable_resource_link_1.link_type.to_s,
          'linkText' => issuable_resource_link_1.link_text
        )
      end
    end

    context 'when user does not have permission' do
      before do
        project.add_guest(current_user)
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'

      it 'returns empty results' do
        expect(issuable_resource_links).to be_empty
      end
    end
  end

  context 'when feature is unavailable' do
    before do
      stub_licensed_features(issuable_resource_links: false)
      project.add_reporter(current_user)
      post_graphql(query, current_user: current_user)
    end

    it_behaves_like 'a working graphql query'

    it 'returns empty results' do
      expect(issuable_resource_links).to be_empty
    end
  end

  context 'when authenticated with a granular personal access token' do
    let_it_be(:other_project) { create(:project, reporters: current_user) }
    let_it_be(:other_incident) { create(:incident, project: other_project) }
    let_it_be(:other_link) { create(:issuable_resource_link, issue: other_incident) }

    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:issuable_resource_link_fields) { 'nodes { id }' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:permissions) { [:read_issue, :read_issuable_resource_link] }
    let(:assignables) do
      permissions.map { |permission| ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name }
    end

    let(:pat) { create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project), permissions: assignables) }

    before_all do
      project.add_reporter(current_user)
    end

    before do
      stub_licensed_features(issuable_resource_links: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_issue, :read_issuable_resource_link]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_issue do
      let(:parent_data_path) { %i[issue] }
      let(:field_data_path) { %i[issue issuable_resource_links] }
    end

    it 'returns the resource links of the incident', :aggregate_failures do
      request

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:issue, :issuable_resource_links, :nodes, :id))
        .to contain_exactly(issuable_resource_link_1.to_global_id.to_s, issuable_resource_link_2.to_global_id.to_s)
    end

    context 'when the incident is in another project' do
      let(:params) { { incident_id: other_incident.to_global_id.to_s } }

      it 'does not return links the token cannot read', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:issue, :issuable_resource_links, :nodes)).to be_empty
      end

      context 'when the token also covers the other project' do
        let(:pat) do
          create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project), permissions: assignables,
            additional_scopes: [{ boundary: ::Authz::Boundary.for(other_project), permissions: assignables }])
        end

        it 'returns the links of the other incident', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:issue, :issuable_resource_links, :nodes, :id))
            .to contain_exactly(other_link.to_global_id.to_s)
        end
      end
    end
  end
end
