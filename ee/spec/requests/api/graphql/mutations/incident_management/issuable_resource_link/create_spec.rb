# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating an issuable resource link', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, reporters: user) }
  let_it_be(:incident) { create(:incident, project: project) }
  let_it_be(:link_text) { 'Incident zoom link' }

  let(:link) { 'https://gitlab.zoom.us/incident_link' }
  let(:link_type) { :zoom }
  let(:input) { { id: incident.to_global_id.to_s, link: link, link_text: link_text, link_type: link_type } }
  let(:mutation) do
    graphql_mutation(:issuable_resource_link_create, input) do
      <<~QL
        clientMutationId
        errors
        issuableResourceLink {
          id
          issue { id title }
          link
          linkText
          linkType
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:issuable_resource_link_create) }

  before do
    stub_licensed_features(issuable_resource_links: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:create_issuable_resource_link, :read_issuable_resource_link, :read_issue] do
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

    context 'with create_issuable_resource_link, read_issuable_resource_link and read_issue' do
      let(:permissions) { [:create_issuable_resource_link, :read_issuable_resource_link, :read_issue] }

      it 'returns the created link', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('issuableResourceLink', 'link')).to eq(link)
      end
    end

    context 'with only create_issuable_resource_link' do
      let(:permissions) { [:create_issuable_resource_link] }

      it 'creates the link without returning it', :aggregate_failures do
        expect { request }.to change { incident.issuable_resource_links.count }.by(1)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['issuableResourceLink']).to be_nil
      end
    end
  end

  it 'creates issuable resource link', :aggregate_failures do
    post_graphql_mutation(mutation, current_user: user)

    issuable_resource_link = mutation_response['issuableResourceLink']

    expect(response).to have_gitlab_http_status(:success)
    expect(issuable_resource_link).to include(
      'issue' => {
        'id' => incident.to_global_id.to_s,
        'title' => incident.title
      },
      'link' => link,
      'linkType' => link_type.to_s,
      'linkText' => link_text
    )
  end

  context 'returns error' do
    context 'when link is invalid' do
      let(:link) { 'ftp://file_service.link' }

      it 'returns nil' do
        post_graphql_mutation(mutation, current_user: user)

        issuable_resource_link = mutation_response['issuableResourceLink']

        expect(issuable_resource_link).to be_nil
        expect(mutation_response['errors']).to contain_exactly('Link is blocked: Only allowed schemes are http, https')
      end
    end
  end
end
