# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Updating an on-call schedule', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: user) }
  let_it_be(:oncall_schedule) { create(:incident_management_oncall_schedule, project: project) }

  let(:variables) do
    {
      project_path: project.full_path,
      iid: oncall_schedule.iid.to_s,
      name: 'Updated name',
      description: 'Updated description',
      timezone: 'America/New_York'
    }
  end

  let(:mutation) do
    graphql_mutation(:oncall_schedule_update, variables) do
      <<~QL
        clientMutationId
        errors
        oncallSchedule {
          iid
          name
          description
          timezone
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:oncall_schedule_update) }

  before do
    stub_licensed_features(oncall_schedules: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:update_oncall_schedule, :read_incident_management_oncall_schedule] do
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

    context 'with update_oncall_schedule and read_incident_management_oncall_schedule' do
      let(:permissions) { [:update_oncall_schedule, :read_incident_management_oncall_schedule] }

      it 'returns the updated schedule', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('oncallSchedule', 'name')).to eq(variables[:name])
      end
    end

    context 'with only update_oncall_schedule' do
      let(:permissions) { [:update_oncall_schedule] }

      it 'updates the schedule without returning it', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response['oncallSchedule']).to be_nil
        expect(oncall_schedule.reload.name).to eq(variables[:name])
      end
    end
  end

  it 'updates the on-call schedule' do
    post_graphql_mutation(mutation, current_user: user)

    oncall_schedule_response = mutation_response['oncallSchedule']

    expect(response).to have_gitlab_http_status(:success)
    expect(oncall_schedule_response.slice(*%w[iid name description timezone])).to eq(
      'iid' => oncall_schedule.iid.to_s,
      'name' => variables[:name],
      'description' => variables[:description],
      'timezone' => variables[:timezone]
    )
  end
end
