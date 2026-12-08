# frozen_string_literal: true

require 'spec_helper'
require_relative './shared'

# noinspection RubyArgCount -- Rubymine detecting wrong types, it thinks some #create are from Minitest, not FactoryBot
RSpec.describe 'Query.workspace.workspaceVariables (with no arguments)', feature_category: :workspaces do
  include_context 'for a Query.workspace.workspaceVariables query'

  context 'with non-admin user' do
    let_it_be(:authorized_user) { workspace.user }
    let_it_be(:unauthorized_user) { create(:user) }

    it_behaves_like 'multiple workspace_variables query'
  end

  context 'with admin user' do
    let_it_be(:authorized_user) { create(:admin) }
    let_it_be(:unauthorized_user) { create(:user) }

    it_behaves_like 'multiple workspace_variables query', authorized_user_is_admin: true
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

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      :read_workspace_variable do
      let(:skipped_data_path) { %i[workspace workspaceVariables nodes key] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_workspace do
      let(:parent_data_path) { %i[workspace] }
      let(:field_data_path) { %i[workspace workspaceVariables] }

      before do
        allow_next_found_instance_of(PersonalAccessToken) do |token|
          allow(token).to receive(:permitted_for_boundary?).and_call_original
          allow(token).to receive(:permitted_for_boundary?)
            .with(anything, :read_workspace_variable).and_return(false)
        end
      end
    end

    context 'when the token can read the workspace' do
      let(:token_permissions) { %i[read_workspace] }

      it 'returns the variables of the workspace', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:workspace, :workspaceVariables, :nodes, :key))
          .to eq([workspace_user_env_variable.key])
      end
    end

    context 'when the token can only read the project' do
      let(:token_permissions) { %i[read_project] }

      it 'returns neither the workspace nor its variables', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:workspace, :workspaceVariables, :nodes, :key)).to be_nil
      end
    end
  end
end
