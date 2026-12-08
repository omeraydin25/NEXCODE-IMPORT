# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Creating a new on-call schedule', feature_category: :incident_management do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project, maintainers: current_user) }
  let_it_be(:schedule) { create(:incident_management_oncall_schedule, project: project) }

  let(:args) do
    {
      project_path: project.full_path,
      name: 'On-call rotation',
      schedule_iid: schedule.iid.to_s,
      starts_at: {
        date: "2020-09-19",
        time: "09:00"
      },
      rotation_length: {
        length: 1,
        unit: 'DAYS'
      },
      participants: [
        {
          username: current_user.username,
          colorWeight: "WEIGHT_500",
          colorPalette: "BLUE"
        }
      ]
    }
  end

  let(:mutation) do
    graphql_mutation(:oncall_rotation_create, args) do
      <<~QL
        clientMutationId
        errors
        oncallRotation {
          id
          name
          startsAt
          length
          lengthUnit
          participants {
            nodes {
              user {
                id
                username
              }
            }
          }
        }
      QL
    end
  end

  let(:mutation_response) { graphql_mutation_response(:oncall_rotation_create) }

  before do
    stub_licensed_features(oncall_schedules: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :create_oncall_rotation do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
  end

  context 'when authenticated with a granular personal access token' do
    let(:mutation) { graphql_mutation(:oncall_rotation_create, args, 'errors oncallRotation { id name }') }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
    let(:pat) do
      create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
        permissions: permissions.map do |permission|
          ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
        end)
    end

    context 'with create_oncall_rotation and read_incident_management_oncall_schedule' do
      let(:permissions) { [:create_oncall_rotation, :read_incident_management_oncall_schedule] }

      it 'returns the created rotation', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(mutation_response.dig('oncallRotation', 'name')).to eq(args[:name])
      end
    end

    context 'with only create_oncall_rotation' do
      let(:permissions) { [:create_oncall_rotation] }

      it 'creates the rotation without returning it', :aggregate_failures do
        expect { request }.to change { schedule.rotations.count }.by(1)

        expect_graphql_errors_to_be_empty
        expect(mutation_response['oncallRotation']).to be_nil
      end
    end
  end

  it 'creates a new on-call rotation', :aggregate_failures do
    post_graphql_mutation(mutation, current_user: current_user)

    new_oncall_rotation = ::IncidentManagement::OncallRotation.last!
    oncall_rotation_response = mutation_response['oncallRotation']

    expect(response).to have_gitlab_http_status(:success)

    expect(oncall_rotation_response.slice(*%w[id name length lengthUnit])).to match a_graphql_entity_for(
      new_oncall_rotation,
      'name' => args[:name],
      'length' => 1,
      'lengthUnit' => 'DAYS'
    )

    start_time = "#{args[:starts_at][:date]} #{args[:starts_at][:time]}".in_time_zone(schedule.timezone)
    expect(Time.parse(oncall_rotation_response['startsAt'])).to eq(start_time)

    expect(oncall_rotation_response.dig('participants', 'nodes')).to contain_exactly a_hash_including(
      'user' => a_graphql_entity_for(current_user, :username)
    )
  end

  %i[project_path schedule_iid name starts_at rotation_length participants].each do |argument|
    context "without required argument #{argument}" do
      before do
        args.delete(argument)
      end

      it_behaves_like 'an invalid argument to the mutation', argument_name: argument
    end
  end

  context 'when the rotation length is out of bounds' do
    where(:length, :unit, :message) do
      -1 | 'HOURS' | 'Length must be greater than 0'
      0  | 'DAYS'  | 'Length must be greater than 0'
      53 | 'WEEKS' | 'Rotation length must be at most 52 weeks'
    end

    with_them do
      before do
        args[:rotation_length] = { length: length, unit: unit }
      end

      it 'returns a validation error and does not create the rotation' do
        expect { post_graphql_mutation(mutation, current_user: current_user) }
          .not_to change { IncidentManagement::OncallRotation.count }

        expect(mutation_response['errors']).to contain_exactly(message)
        expect(mutation_response['oncallRotation']).to be_nil
      end
    end
  end

  context 'time is invalid' do
    before do
      args[:starts_at][:time] = '999:999'
    end

    it 'returns the on-call rotation with errors' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(graphql_errors).to include(a_hash_including('message' => 'Time given is invalid'))
    end
  end

  context 'date is invalid' do
    before do
      args[:starts_at][:date] = 'incorrect date'
    end

    it 'returns the on-call rotation with errors' do
      post_graphql_mutation(mutation, current_user: current_user)

      expect(graphql_errors).to include(a_hash_including('message' => 'Date given is invalid'))
    end
  end
end
