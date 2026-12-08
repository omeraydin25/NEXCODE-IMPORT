# frozen_string_literal: true

require 'spec_helper'
require_relative './shared'

RSpec.describe 'Query.workspaces(ids: [RemoteDevelopmentWorkspaceID!])', feature_category: :workspaces do
  include_context 'with ids argument'
  include_context 'for a Query.workspaces query'

  it_behaves_like 'multiple workspaces query', authorized_user_is_admin: true

  context 'with a fine-grained personal access token' do
    include_context 'in licensed environment'

    let(:user) { authorized_user }
    let(:boundary_object) { workspace.project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
    let(:token_assignables) do
      token_permissions.map { |p| ::Authz::PermissionGroups::Assignable.preferred_for_permission(p).name }
    end

    let(:pat) do
      create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary_object),
        permissions: token_assignables)
    end

    context 'when the query names one workspace' do
      let(:ids) { [workspace.to_global_id.to_s] }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_workspace
    end

    context 'when the token can read the workspaces of one project' do
      let(:token_permissions) { %i[read_workspace] }

      it 'returns only the workspace of that project', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:workspaces, :nodes, :id)).to eq([workspace.to_global_id.to_s])
      end
    end

    context 'when the token can only read the project' do
      let(:token_permissions) { %i[read_project] }

      it 'returns no workspace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:workspaces, :nodes, :id)).to be_empty
      end
    end
  end
end
