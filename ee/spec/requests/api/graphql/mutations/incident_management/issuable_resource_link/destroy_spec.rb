# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Removing an issuable resource link', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, reporters: user) }
  let_it_be(:incident) { create(:incident, project: project) }
  let_it_be(:issuable_resource_link) { create(:issuable_resource_link, issue: incident) }

  let(:variables) { { id: issuable_resource_link.to_global_id.to_s } }

  let(:mutation) do
    graphql_mutation(:issuable_resource_link_destroy, variables) do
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

  let(:mutation_response) { graphql_mutation_response(:issuable_resource_link_destroy) }

  before do
    stub_licensed_features(issuable_resource_links: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:delete_issuable_resource_link, :read_issuable_resource_link, :read_issue] do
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

    context 'with delete_issuable_resource_link, read_issuable_resource_link and read_issue' do
      let(:permissions) { [:delete_issuable_resource_link, :read_issuable_resource_link, :read_issue] }

      it 'returns the removed link', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('issuableResourceLink', 'id')).to eq(issuable_resource_link.to_global_id.to_s)
      end
    end

    context 'with only delete_issuable_resource_link' do
      let(:permissions) { [:delete_issuable_resource_link] }

      it 'removes the link without returning it', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response['issuableResourceLink']).to be_nil
        expect { issuable_resource_link.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end
  end

  it 'removes the issuable resource link', :aggregate_failures do
    post_graphql_mutation(mutation, current_user: user)

    issuable_resource_link_response = mutation_response['issuableResourceLink']

    expect(response).to have_gitlab_http_status(:success)
    expect(issuable_resource_link_response).to include(
      'issue' => {
        'id' => incident.to_global_id.to_s,
        'title' => incident.title
      },
      'link' => issuable_resource_link.link,
      'linkType' => issuable_resource_link.link_type.to_s,
      'linkText' => issuable_resource_link.link_text
    )
    expect { issuable_resource_link.reload }.to raise_error ActiveRecord::RecordNotFound
  end
end
