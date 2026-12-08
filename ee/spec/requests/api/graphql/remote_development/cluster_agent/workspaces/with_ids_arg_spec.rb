# frozen_string_literal: true

require 'spec_helper'
require_relative './shared'

RSpec.describe 'Query.project.clusterAgent.workspaces(ids: [RemoteDevelopmentWorkspaceID!])', feature_category: :workspaces do
  include_context 'with ids argument'
  include_context 'for a Query.project.clusterAgent.workspaces query'

  it_behaves_like 'multiple workspaces query'

  context 'with a fine-grained personal access token' do
    include_context 'in licensed environment'

    let(:user) { authorized_user }
    let(:boundary_object) { agent_project }
    let(:workspace_project) { workspace.project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:token_assignables) do
      token_permissions.map { |p| ::Authz::PermissionGroups::Assignable.preferred_for_permission(p).name }
    end

    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: token_assignables, additional_scopes: workspace_project_scopes)
    end

    let(:workspace_project_scopes) { [] }

    it_behaves_like 'authorizing granular token permissions for GraphQL', %i[read_project read_cluster_agent],
      additional_boundaries: { workspace_project: :read_workspace }

    it_behaves_like 'denying a granular token that only authorizes the parent of a field',
      %i[read_project read_cluster_agent] do
      let(:parent_data_path) { %i[project clusterAgent] }
      let(:field_data_path) { %i[project clusterAgent workspaces] }
    end

    context 'when the token can read workspaces only in the project of the agent' do
      let(:token_permissions) { %i[read_project read_cluster_agent read_workspace] }

      it 'does not return the workspace of another project', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:project, :clusterAgent, :workspaces, :nodes, :id)).to be_empty
      end
    end

    context 'when the token can also read the workspaces of the project of the workspace' do
      let(:token_permissions) { %i[read_project read_cluster_agent] }
      let(:workspace_project_scopes) do
        [{
          boundary: ::Authz::Boundary.for(workspace_project),
          permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_workspace).name]
        }]
      end

      it 'returns the workspace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:project, :clusterAgent, :workspaces, :nodes, :id))
          .to eq([workspace.to_global_id.to_s])
      end
    end
  end
end
