# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating a new HTTP Integration', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: current_user) }

  let(:variables) do
    {
      project_path: project.full_path,
      active: false,
      name: 'New HTTP Integration'
    }
  end

  let(:mutation) do
    graphql_mutation(:http_integration_create, variables) do
      <<~QL
         clientMutationId
         errors
         integration {
           id
           type
           name
           active
           token
           url
           apiUrl
         }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:http_integration_create) }

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:create_http_integration, :read_http_integration] do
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

    context 'with create_http_integration and read_http_integration' do
      let(:permissions) { [:create_http_integration, :read_http_integration] }

      it 'returns the created integration', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('integration', 'name')).to eq('New HTTP Integration')
      end
    end

    context 'with only create_http_integration' do
      let(:permissions) { [:create_http_integration] }

      it 'creates the integration without returning it', :aggregate_failures do
        expect { request }.to change { project.alert_management_http_integrations.count }.by(1)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['integration']).to be_nil
      end
    end
  end

  it_behaves_like 'creating a new HTTP integration'

  context 'with type argument' do
    let(:variables) do
      {
        project_path: project.full_path,
        active: false,
        name: 'New HTTP Integration',
        type: 'PROMETHEUS'
      }
    end

    it_behaves_like 'creating a new HTTP integration', 'PROMETHEUS'
  end

  context 'with invalid type argument' do
    let(:variables) do
      {
        project_path: project.full_path,
        active: false,
        name: 'New HTTP Integration',
        type: 'UNKNOWN'
      }
    end

    it_behaves_like 'an invalid argument to the mutation', argument_name: :type
  end

  [:project_path, :active, :name].each do |argument|
    context "without required argument #{argument}" do
      before do
        variables.delete(argument)
      end

      it_behaves_like 'an invalid argument to the mutation', argument_name: argument
    end
  end
end
