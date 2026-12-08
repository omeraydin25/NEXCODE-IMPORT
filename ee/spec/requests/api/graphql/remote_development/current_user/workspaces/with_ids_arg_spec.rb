# frozen_string_literal: true

require 'spec_helper'
require_relative './shared'

RSpec.describe 'Query.currentUser.workspaces(ids: [RemoteDevelopmentWorkspaceID!])', feature_category: :workspaces do
  include_context 'with ids argument'
  include_context 'for a Query.currentUser.workspaces query'

  it_behaves_like 'multiple workspaces query'

  context 'with a fine-grained personal access token' do
    include_context 'in licensed environment'

    let(:user) { authorized_user }
    let(:boundary_object) { :user }
    let(:workspace_project) { workspace.project }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_user,
      additional_boundaries: { workspace_project: :read_workspace }

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_user do
      let(:parent_data_path) { %i[currentUser] }
      let(:field_data_path) { %i[currentUser workspaces] }
    end

    context 'when the token can read the user and the workspaces of the project' do
      let(:pat) do
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user),
          permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_user).name],
          additional_scopes: [{
            boundary: ::Authz::Boundary.for(workspace_project),
            permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_workspace).name]
          }])
      end

      it 'returns the workspace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:currentUser, :workspaces, :nodes, :id)).to eq([workspace.to_global_id.to_s])
      end
    end

    context 'when the workspaces are read through Query.user' do
      let(:query) do
        graphql_query_for(:user, { id: user.to_global_id.to_s }, query_graphql_field('workspaces', args, fields))
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_user,
        additional_boundaries: { workspace_project: :read_workspace }

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_user do
        let(:parent_data_path) { %i[user] }
        let(:field_data_path) { %i[user workspaces] }
      end

      context 'when the token can read the user and the workspaces of the project' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user),
            permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_user).name],
            additional_scopes: [{
              boundary: ::Authz::Boundary.for(workspace_project),
              permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_workspace).name]
            }])
        end

        it 'returns the workspace', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:user, :workspaces, :nodes, :id)).to eq([workspace.to_global_id.to_s])
        end
      end
    end
  end
end
