# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Setting the status of an alert', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, developers: user) }

  let(:alert) { create(:alert_management_alert, project: project) }
  let(:input) { { status: 'ACKNOWLEDGED' } }

  let(:mutation) do
    variables = {
      project_path: project.full_path,
      iid: alert.iid.to_s
    }
    graphql_mutation(:update_alert_status, variables.merge(input)) do
      <<~QL
         clientMutationId
         errors
         alert {
           iid
           status
         }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:update_alert_status) }

  it_behaves_like 'authorizing granular token permissions for GraphQL', [:update_alert, :read_alert] do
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

    context 'with update_alert and read_alert' do
      let(:permissions) { [:update_alert, :read_alert] }

      it 'returns the alert with its new status', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('alert', 'status')).to eq(input[:status])
      end
    end

    context 'with only update_alert' do
      let(:permissions) { [:update_alert] }

      it 'updates the status without returning the alert', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response['alert']).to be_nil
        expect(alert.reload.status_name).to eq(:acknowledged)
      end
    end
  end

  it 'updates the status of the alert' do
    post_graphql_mutation(mutation, current_user: user)

    expect(response).to have_gitlab_http_status(:success)
    expect(mutation_response['alert']['status']).to eq(input[:status])
  end
end
