# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Member and standard roles with a granular personal access token', feature_category: :permissions do
  include GraphqlHelpers

  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  before do
    stub_licensed_features(custom_roles: true)
  end

  context 'when on SaaS', :saas do
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:project) { create(:project, :private, group: group) }
    let_it_be(:member_role) { create(:member_role, namespace: group, read_code: true) }
    let_it_be(:user) { create(:user, owner_of: group) }

    let(:boundary_object) { group }

    def group_query(fields)
      graphql_query_for(:group, { full_path: group.full_path }, fields)
    end

    context 'when requesting the member roles of a group' do
      let(:query) { group_query('memberRoles { nodes { id } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', [:read_group, :read_member_role]

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group] }
        let(:field_data_path) { %i[group member_roles] }
      end

      context 'when the token authorizes reading member roles' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(group),
            permissions: assignables_for(:read_group, :read_member_role))
        end

        it 'returns the member role', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:group, :member_roles, :nodes).pluck('id'))
            .to contain_exactly(member_role.to_global_id.to_s)
        end
      end
    end

    context 'when requesting the member roles through a project' do
      let(:query) do
        graphql_query_for(:project, { full_path: project.full_path }, 'id memberRoles { nodes { id } }')
      end

      context 'when the token authorizes reading member roles of the group' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
            permissions: assignables_for(:read_project),
            additional_scopes: [
              { boundary: ::Authz::Boundary.for(group), permissions: assignables_for(:read_member_role) }
            ])
        end

        it 'returns the member role', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:project, :member_roles, :nodes).pluck('id'))
            .to contain_exactly(member_role.to_global_id.to_s)
        end
      end

      context 'when the token only authorizes the project' do
        let(:pat) do
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(project),
            permissions: assignables_for(:read_project))
        end

        it 'returns the project without the member role', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(:project, :id)).to eq(project.to_global_id.to_s)
          expect(graphql_data_at(:project, :member_roles, :nodes)).to be_empty
        end
      end
    end

    context 'when requesting the enabled permissions of a member role' do
      let(:query) { group_query('memberRoles { nodes { enabledPermissions { nodes { value } } } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_member_role] do
        let(:skipped_data_path) { [:group, :member_roles, :nodes, 0, :enabled_permissions, :nodes, 0, :value] }
      end
    end

    context 'when requesting the standard roles of a group' do
      let(:query) { group_query('standardRoles { nodes { accessLevel } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_member_role] do
        let(:skipped_data_path) { [:group, :standard_roles, :nodes, 0, :access_level] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group] }
        let(:field_data_path) { %i[group standard_roles] }
      end
    end

    context 'when requesting a standard role of a group' do
      let(:query) { group_query('standardRole(accessLevel: DEVELOPER) { accessLevel }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        [:read_group, :read_member_role] do
        let(:skipped_data_path) { %i[group standard_role access_level] }
      end

      it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
        let(:parent_data_path) { %i[group] }
        let(:field_data_path) { %i[group standard_role] }
      end
    end
  end

  context 'when on self-managed', :enable_admin_mode do
    let_it_be(:member_role) { create(:member_role, :instance, read_code: true) }
    let_it_be(:user) { create(:admin) }

    let(:boundary_object) { :instance }

    context 'when requesting the member roles of the instance' do
      let(:query) { graphql_query_for(:member_roles, {}, 'nodes { id enabledPermissions { nodes { value } } }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_member_role

      it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
        :read_member_role do
        let(:skipped_data_path) { [:member_roles, :nodes, 0, :enabled_permissions, :nodes, 0, :value] }
      end
    end

    context 'when requesting a member role of the instance' do
      let(:query) { graphql_query_for(:member_role, { id: member_role.to_global_id.to_s }, 'id') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_member_role
    end

    context 'when requesting the customizable permissions of the instance' do
      let(:query) { graphql_query_for(:member_role_permissions, {}, 'nodes { value }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_member_role
    end

    context 'when requesting the standard roles of the instance' do
      let(:query) { graphql_query_for(:standard_roles, {}, 'nodes { accessLevel }') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_member_role
    end

    context 'when requesting a standard role of the instance' do
      let(:query) { graphql_query_for(:standard_role, { access_level: :DEVELOPER }, 'accessLevel') }

      it_behaves_like 'authorizing granular token permissions for GraphQL', :read_member_role
    end
  end

  def assignables_for(*permissions)
    permissions.map { |permission| ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name }
  end
end
