# frozen_string_literal: true

require 'spec_helper'
require_relative './shared'

# NOTE: Even though this single-workspace spec only has one field scenario to test, we still use similar
#       shared examples patterns and structure as the other multi-workspace query specs, for consistency.

# noinspection RubyArgCount -- Rubymine detecting wrong types, it thinks some #create are from Minitest, not FactoryBot
RSpec.describe 'Query.workspace(id: RemoteDevelopmentWorkspaceID!)', feature_category: :workspaces do
  include_context 'with id arg'
  include_context 'for a Query.workspace query'

  context 'with non-admin user' do
    let_it_be(:authorized_user) { workspace.user }
    let_it_be(:unauthorized_user) { create(:user) }

    it_behaves_like 'single workspace query'
  end

  context 'with admin user' do
    let_it_be(:authorized_user) { create(:admin) }
    let_it_be(:unauthorized_user) { create(:user) }

    it_behaves_like 'single workspace query', authorized_user_is_admin: true
  end

  context 'with a fine-grained personal access token' do
    include_context 'in licensed environment'

    let_it_be(:authorized_user) { workspace.user }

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

    it_behaves_like 'authorizing granular token permissions for GraphQL', :read_workspace

    context 'when the token can read the workspace' do
      let(:token_permissions) { %i[read_workspace] }

      it 'returns the workspace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:workspace, :id)).to eq(workspace.to_global_id.to_s)
      end
    end

    context 'when the token can only read the project' do
      let(:token_permissions) { %i[read_project] }

      it 'does not return the workspace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:workspace)).to be_nil
      end
    end
  end
end
