# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Updating an existing HTTP Integration', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: current_user) }
  let_it_be(:integration) { create(:alert_management_http_integration, project: project) }

  let(:mutation) do
    variables = {
      id: GitlabSchema.id_from_object(integration).to_s,
      name: 'Modified Name',
      active: false
    }
    graphql_mutation(:http_integration_update, variables) do
      <<~QL
         clientMutationId
         errors
         integration {
           id
           name
           active
           url
         }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:http_integration_update) }

  before do
    allow_unlimited_graphql_complexity
    allow_unlimited_graphql_depth
    allow_unlimited_validation_timeout
    # Optional, if you suspect recursion issues, though less common for timeouts:
    # allow_high_graphql_recursion
  end

  it_behaves_like 'updating an existing HTTP integration'

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:update_http_integration, :read_http_integration] do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'when authenticated with a granular personal access token' do
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    let(:pat) do
      create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
        end)
    end

    context 'with update_http_integration and read_http_integration' do
      let(:permissions) { [:update_http_integration, :read_http_integration] }

      it 'returns the updated integration', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('integration', 'name')).to eq('Modified Name')
      end
    end

    context 'with only update_http_integration' do
      let(:permissions) { [:update_http_integration] }

      it 'updates the integration without returning it', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response['integration']).to be_nil
        expect(integration.reload.name).to eq('Modified Name')
      end
    end
  end
end
