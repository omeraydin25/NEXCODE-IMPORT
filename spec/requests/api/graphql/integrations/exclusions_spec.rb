# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying for integration exclusions', feature_category: :integrations do
  include GraphqlHelpers
  let_it_be(:project) { create(:project) }
  let_it_be(:project2) { create(:project) }
  let_it_be(:admin_user) { create(:admin) }
  let_it_be(:user) { create(:user) }
  let(:current_user) { admin_user }
  let(:query) { graphql_query_for('integrationExclusions', args, fields) }
  let(:args) { { 'integrationName' => :BEYOND_IDENTITY } }
  let(:fields) do
    <<~GRAPHQL
      nodes {
        project {
          id
        }
      }
    GRAPHQL
  end

  context 'when the user is authorized' do
    let!(:instance_integration)  { create(:beyond_identity_integration, :instance) }
    let!(:integration_exclusion) do
      create(:beyond_identity_integration, active: false, project: project2, inherit_from_id: nil)
    end

    let!(:propagated_integration) do
      create(:beyond_identity_integration, active: false, project: project,
        inherit_from_id: instance_integration.id)
    end

    before do
      post_graphql(query, current_user: current_user)
    end

    it_behaves_like 'a working graphql query that returns data'

    it 'returns projects that are custom exclusions' do
      nodes = graphql_data['integrationExclusions']['nodes']
      expect(nodes.size).to eq(1)
      expect(nodes).to include(a_hash_including('project' => { 'id' => project2.to_global_id.to_s }))
    end
  end

  context 'when the user is not authorized' do
    let(:current_user) { user }

    it 'responds with an error' do
      post_graphql(query, current_user: current_user)
      expect(graphql_errors.first['message']).to eq(
        Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR
      )
    end
  end

  context 'when the user is not authenticated' do
    let(:current_user) { nil }

    it 'responds with an error' do
      post_graphql(query, current_user: current_user)
      expect(graphql_errors.first['message']).to eq(
        Gitlab::Graphql::Authorize::AuthorizeResource::RESOURCE_ACCESS_ERROR
      )
    end
  end

  context 'when authenticating with a granular token' do
    let_it_be(:instance_integration) { create(:beyond_identity_integration, :instance) }
    let_it_be(:integration_exclusion) do
      create(:beyond_identity_integration, active: false, project: project2, inherit_from_id: nil)
    end

    let(:user) { admin_user }
    let(:boundary_object) { :instance }

    def granular_pat_with(instance_permissions, projects: [project2])
      create(:granular_pat, user: admin_user, boundary: ::Authz::Boundary.for(:instance),
        permissions: instance_permissions,
        additional_scopes: projects.map { |p| { boundary: ::Authz::Boundary.for(p), permissions: [:read_project] } })
    end

    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_integration_exclusion,
      additional_boundaries: { project2: :read_project } do
      let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    end

    it 'returns no exclusion to a token that only reads the excluded project', :aggregate_failures do
      post_graphql(query, token: { personal_access_token: granular_pat_with([]) })

      expect_graphql_errors_to_be_empty
      expect(graphql_data_at(:integration_exclusions, :nodes)).to be_empty
    end

    context 'with a token that holds read_integration_exclusion' do
      let!(:pat) { granular_pat_with([:read_integration_exclusion], projects: [project2, project]) }

      it 'returns the excluded projects', :aggregate_failures do
        post_graphql(query, token: { personal_access_token: pat })

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:integration_exclusions, :nodes, :project, :id))
          .to contain_exactly(project2.to_global_id.to_s)
      end

      it 'avoids N+1 queries' do
        post_graphql(query, token: { personal_access_token: pat })

        control = ActiveRecord::QueryRecorder.new do
          post_graphql(query, token: { personal_access_token: pat })
        end

        create(:beyond_identity_integration, active: false, project: project, inherit_from_id: nil)

        expect do
          post_graphql(query, token: { personal_access_token: pat })
        end.not_to exceed_query_limit(control)
      end
    end
  end
end
