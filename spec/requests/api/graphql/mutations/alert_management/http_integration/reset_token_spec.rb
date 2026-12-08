# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Resetting a token on an existing HTTP Integration', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: user) }
  let_it_be(:integration) { create(:alert_management_http_integration, project: project) }

  let(:mutation) do
    variables = {
      id: GitlabSchema.id_from_object(integration).to_s
    }
    graphql_mutation(:http_integration_reset_token, variables) do
      <<~QL
         clientMutationId
         errors
         integration {
           id
           token
         }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:http_integration_reset_token) }

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:update_http_integration, :read_http_integration] do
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

    context 'with update_http_integration and read_http_integration' do
      let(:permissions) { [:update_http_integration, :read_http_integration] }

      it 'returns the new token', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('integration', 'token')).to eq(integration.reload.token)
      end
    end

    context 'with only update_http_integration' do
      let(:permissions) { [:update_http_integration] }

      it 'resets the token without returning the integration', :aggregate_failures do
        expect { request }.to change { integration.reload.token }

        expect_graphql_errors_to_be_empty
        expect(mutation_response['integration']).to be_nil
      end
    end
  end

  it 'updates the integration' do
    previous_token = integration.token

    post_graphql_mutation(mutation, current_user: user)
    integration_response = mutation_response['integration']

    expect(response).to have_gitlab_http_status(:success)
    expect(integration_response['id']).to eq(GitlabSchema.id_from_object(integration).to_s)
    expect(integration_response['token']).not_to eq(previous_token)
    expect(integration_response['token']).to eq(integration.reload.token)
  end
end
