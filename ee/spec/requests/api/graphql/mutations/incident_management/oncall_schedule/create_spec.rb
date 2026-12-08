# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating a new on-call schedule', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: current_user) }

  let(:variables) do
    {
      project_path: project.full_path,
      name: 'New on-call schedule',
      description: 'on-call schedule description',
      timezone: 'Europe/Berlin'
    }
  end

  let(:mutation) do
    graphql_mutation(:oncall_schedule_create, variables) do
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

  let(:mutation_response) { graphql_mutation_response(:oncall_schedule_create) }

  before do
    stub_licensed_features(oncall_schedules: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:create_oncall_schedule, :read_incident_management_oncall_schedule] do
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

    context 'with create_oncall_schedule and read_incident_management_oncall_schedule' do
      let(:permissions) { [:create_oncall_schedule, :read_incident_management_oncall_schedule] }

      it 'returns the created schedule', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('oncallSchedule', 'name')).to eq('New on-call schedule')
      end
    end

    context 'with only create_oncall_schedule' do
      let(:permissions) { [:create_oncall_schedule] }

      it 'creates the schedule without returning it', :aggregate_failures do
        expect { request }.to change { project.incident_management_oncall_schedules.count }.by(1)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['oncallSchedule']).to be_nil
      end
    end
  end

  it 'create a new on-call schedule' do
    post_graphql_mutation(mutation, current_user: current_user)

    new_oncall_schedule = ::IncidentManagement::OncallSchedule.last!
    oncall_schedule_response = mutation_response['oncallSchedule']

    expect(response).to have_gitlab_http_status(:success)
    expect(oncall_schedule_response.slice(*%w[iid name description timezone])).to eq(
      'iid' => new_oncall_schedule.iid.to_s,
      'name' => 'New on-call schedule',
      'description' => 'on-call schedule description',
      'timezone' => 'Europe/Berlin'
    )
  end

  %i[project_path name timezone].each do |argument|
    context "without required argument #{argument}" do
      before do
        variables.delete(argument)
      end

      it_behaves_like 'an invalid argument to the mutation', argument_name: argument
    end
  end
end
