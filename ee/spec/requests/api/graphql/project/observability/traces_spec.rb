# frozen_string_literal: true

require 'spec_helper'

RSpec.describe "getting a project's linked observability traces", feature_category: :incident_management do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:trace) do
    create(:observability_traces_issues_connection,
      trace_identifier: 'test1',
      issue: create(:issue, project: project)
    )
  end

  let_it_be(:trace2) { create(:observability_traces_issues_connection, issue: create(:issue)) }

  let(:fields) do
    <<~QUERY
      nodes {
        traceIdentifier
        issue {
          title
          webUrl
        }
      }
    QUERY
  end

  let(:query) do
    graphql_query_for(
      'project',
      { 'fullPath' => project.full_path },
      query_graphql_field('observabilityTracesLinks', params, fields)
    )
  end

  let(:params) { {} }

  let(:traces) do
    graphql_data.dig('project', 'observabilityTracesLinks', 'nodes')
  end

  before_all do
    project.add_reporter(current_user)
  end

  context 'when observability features are available' do
    before do
      stub_licensed_features(observability: true)
    end

    context 'when current_user is not a project member' do
      it 'returns all trace connections for a project' do
        post_graphql(query, current_user: create(:user))

        expect(traces).to be_nil
      end
    end

    context 'when no parameters are passed' do
      it 'returns all trace connections for a project' do
        post_graphql(query, current_user: current_user)

        expect(traces.size).to eq(1)
      end
    end

    context 'when trace_identifier is passed' do
      let(:params) { { trace_identifier: 'test1' } }

      it 'returns the correct trace' do
        post_graphql(query, current_user: current_user)

        expect(traces.count).to eq(1)
        expect(traces.first).to eq({
          issue: {
            title: trace.issue.title,
            webUrl: Gitlab::UrlBuilder.build(trace.issue)
          }.stringify_keys,
          traceIdentifier: "test1"
        }.stringify_keys)
      end
    end

    context 'when a non-existent trace_identifier is passed' do
      let(:params) { { trace_identifier: 'aaaaaaaaaa' } }

      it 'returns the correct trace' do
        post_graphql(query, current_user: current_user)

        expect(traces.count).to eq(0)
      end
    end
  end

  context 'when observability features are not licensed' do
    before do
      stub_licensed_features(observability: false)
    end

    it 'returns no results' do
      post_graphql(query, current_user: current_user)

      expect(traces).to be_nil
    end
  end

  context 'when observability features are not enabled' do
    before do
      stub_licensed_features(observability: true)
      stub_feature_flags(observability_features: false)
    end

    it 'returns no results' do
      post_graphql(query, current_user: current_user)

      expect(traces).to be_nil
    end
  end

  context 'when authenticated with a granular personal access token' do
    let(:user) { current_user }
    let(:boundary_object) { project }
    let(:fields) { 'nodes { traceIdentifier }' }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    before do
      stub_licensed_features(observability: true)
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_project, :read_observability]

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_project do
      let(:parent_data_path) { %i[project] }
      let(:field_data_path) { %i[project observability_traces_links] }
    end

    context 'with read_project and read_observability' do
      let(:pat) do
        create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project),
          permissions: [:read_project, :read_observability].map do |permission|
            ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
          end)
      end

      it 'returns the traces linked to the project', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:project, :observability_traces_links, :nodes, :trace_identifier))
          .to contain_exactly(trace.trace_identifier)
      end
    end
  end
end
