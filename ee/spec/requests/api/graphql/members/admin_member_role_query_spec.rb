# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query admin member role', feature_category: :permissions do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:admin) }
  let_it_be(:member_role) { create(:member_role, :admin, name: 'Admin role') }
  let(:query) { graphql_query_for('admin_member_role', { id: member_role.to_global_id.to_s }, 'usersCount') }

  before do
    stub_licensed_features(custom_roles: true)
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_admin_role do
    let(:user) { current_user }
    let(:boundary_object) { :instance }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  end

  context 'with a granular personal access token' do
    let(:user) { current_user }
    let(:boundary_object) { :instance }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

    let(:read_admin_role_pat) do
      create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(:instance),
        permissions: [::Authz::PermissionGroups::Assignable.preferred_for_permission(:read_admin_role).name])
    end

    context 'when requesting the enabled permissions of an admin member role' do
      let(:query) do
        graphql_query_for('admin_member_role', { id: member_role.to_global_id.to_s },
          'enabledPermissions { nodes { value } }')
      end

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_admin_role

      context 'when the token can read admin roles' do
        let(:pat) { read_admin_role_pat }

        it 'returns the enabled permissions', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:admin_member_role, :enabled_permissions, :nodes).pluck('value'))
            .to contain_exactly('READ_ADMIN_USERS')
        end
      end
    end

    context 'when requesting the admin permissions of the instance' do
      let(:query) { graphql_query_for('admin_member_role_permissions', {}, 'nodes { value }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_admin_role

      context 'when the token can read admin roles' do
        let(:pat) { read_admin_role_pat }

        it 'returns the admin permissions', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:admin_member_role_permissions, :nodes).pluck('value'))
            .to include('READ_ADMIN_USERS')
        end
      end
    end
  end
end
