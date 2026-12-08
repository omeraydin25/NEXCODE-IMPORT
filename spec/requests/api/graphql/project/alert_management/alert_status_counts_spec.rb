# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'getting Alert Management Alert counts by status', feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:alert_resolved) { create(:alert_management_alert, :resolved, project: project) }
  let_it_be(:alert_triggered) { create(:alert_management_alert, project: project) }
  let_it_be(:other_project_alert) { create(:alert_management_alert) }

  let(:params) { {} }

  let(:fields) do
    <<~QUERY
      #{all_graphql_fields_for('AlertManagementAlertStatusCountsType'.classify)}
    QUERY
  end

  let(:query) do
    graphql_query_for(
      'project',
      { 'fullPath' => project.full_path },
      query_graphql_field('alertManagementAlertStatusCounts', params, fields)
    )
  end

  context 'with alert data' do
    let(:alert_counts) { graphql_data.dig('project', 'alertManagementAlertStatusCounts') }

    context 'without project permissions' do
      let(:user) { create(:user) }

      before do
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'
      it { expect(alert_counts).to be_nil }
    end

    context 'with project permissions' do
      before do
        project.add_developer(current_user)
        post_graphql(query, current_user: current_user)
      end

      it_behaves_like 'a working graphql query'
      it 'returns the correct counts for each status' do
        expect(alert_counts).to eq(
          'open' => 1,
          'all' => 2,
          'triggered' => 1,
          'acknowledged' => 0,
          'resolved' => 1,
          'ignored' => 0
        )
      end

      context 'with search criteria' do
        let(:params) { { search: alert_resolved.title } }

        it_behaves_like 'a working graphql query'
        it 'returns the correct counts for each status' do
          expect(alert_counts).to eq(
            'open' => 0,
            'all' => 1,
            'triggered' => 0,
            'acknowledged' => 0,
            'resolved' => 1,
            'ignored' => 0
          )
        end
      end
    end
  end

  context 'when authenticated with a granular personal access token' do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:fields) { 'all' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    before_all do
      project.add_developer(current_user)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_alert]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project alert_management_alert_status_counts] }
    end

    context 'with read_project and read_alert' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: [:read_project, :read_alert].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the counts', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:project, :alert_management_alert_status_counts, :all)).to eq(2)
      end
    end
  end
end
