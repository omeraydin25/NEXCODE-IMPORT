# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting Incident Management on-call schedules', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be_with_refind(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }

  let(:params) { {} }

  let(:fields) do
    <<~QUERY
      nodes {
        #{all_graphql_fields_for('IncidentManagementOncallSchedule')}
      }
    QUERY
  end

  let(:query) do
    graphql_query_for(
      'project',
      { 'fullPath' => project.full_path },
      query_graphql_field('incidentManagementOncallSchedules', {}, fields)
    )
  end

  let(:oncall_schedules) { graphql_data.dig('project', 'incidentManagementOncallSchedules', 'nodes') }

  before do
    stub_licensed_features(oncall_schedules: true)
  end

  context 'without project permissions' do
    let(:user) { create(:user) }

    before do
      post_graphql(query, current_user: current_user)
    end

    it_behaves_like 'a working graphql query'

    it { expect(oncall_schedules).to be_nil }
  end

  context 'with project permissions' do
    before_all do
      project.add_maintainer(current_user)
    end

    context 'with unavailable feature' do
      before do
        stub_licensed_features(oncall_schedules: false)
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'

      it { expect(oncall_schedules).to be_empty }
    end

    context 'without on-call schedules' do
      before do
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'

      it { expect(oncall_schedules).to be_empty }
    end

    context 'with on-call schedules' do
      let!(:oncall_schedule) { create(:incident_management_oncall_schedule, project: project) }
      let(:first_oncall_schedule) { oncall_schedules.first }
      let(:last_oncall_schedule) { oncall_schedules.last }

      before do
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'

      it 'returns the correct properties of the on-call schedule' do
        expect(last_oncall_schedule).to include(
          'iid' => oncall_schedule.iid.to_s,
          'name' => oncall_schedule.name,
          'description' => oncall_schedule.description,
          'timezone' => oncall_schedule.timezone
        )
      end

      context 'with an array of iids given' do
        let(:params) { { iids: [oncall_schedule.iid.to_s] } }

        it_behaves_like 'a working graphql query'

        it { expect(oncall_schedules.size).to eq(1) }
        it { expect(first_oncall_schedule['iid']).to eq(oncall_schedule.iid.to_s) }
      end
    end
  end

  context 'when authenticated with a granular personal access token' do
    let_it_be(:oncall_schedule) { create(:incident_management_oncall_schedule, project: project) }
    let_it_be(:oncall_rotation) do
      create(:incident_management_oncall_rotation, :with_active_period, schedule: oncall_schedule)
    end

    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:fields) { 'nodes { iid rotations { nodes { id activePeriod { startTime } } } }' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    before_all do
      project.add_maintainer(current_user)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL',
      [:read_project, :read_incident_management_oncall_schedule]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project incident_management_oncall_schedules] }
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_project, :read_incident_management_oncall_schedule] do
      let(:skipped_data_path) do
        [:project, :incident_management_oncall_schedules, :nodes, 0, :rotations, :nodes, 0, :active_period, :start_time]
      end
    end

    context 'with read_project and read_incident_management_oncall_schedule' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: [:read_project, :read_incident_management_oncall_schedule].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the schedule and its rotation', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:project, :incident_management_oncall_schedules, :nodes, :iid))
          .to contain_exactly(oncall_schedule.iid.to_s)
        expect(graphql_data_at(:project, :incident_management_oncall_schedules, :nodes, :rotations, :nodes, :id))
          .to contain_exactly(oncall_rotation.to_global_id.to_s)
      end
    end
  end
end
