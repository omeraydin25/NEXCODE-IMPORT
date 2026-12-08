# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query admin member roles', feature_category: :permissions do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:admin) }
  let_it_be(:member_role) { create(:member_role, :admin, name: 'Admin role') }
  let(:fields) { 'nodes { usersCount }' }
  let(:query) { graphql_query_for('admin_member_roles', {}, fields) }

  before do
    stub_licensed_features(custom_roles: true)
  end

  context 'when extract_admin_roles_from_member_roles is enabled', :enable_admin_mode do
    let(:fields) do
      'nodes { id name usersCount enabledPermissions { nodes { value } } ldapAdminRoleLinks { nodes { id } } }'
    end

    let_it_be(:ldap_link) { create(:ldap_admin_role_link, member_role: member_role) }

    before do
      stub_feature_flags(extract_admin_roles_from_member_roles: true)
      create(:user_admin_role, admin_role: Authz::AdminRole.find(member_role.id))
    end

    it 'returns admin roles from admin_roles with MemberRole global IDs' do
      post_graphql(query, current_user: current_user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:admin_member_roles, :nodes)).to contain_exactly(
        a_hash_including(
          'id' => member_role.to_global_id.to_s,
          'name' => 'Admin role',
          'usersCount' => 1,
          'enabledPermissions' => { 'nodes' => [{ 'value' => 'READ_ADMIN_USERS' }] },
          'ldapAdminRoleLinks' => { 'nodes' => [{ 'id' => ldap_link.to_global_id.to_s }] }
        )
      )
    end

    it 'does not add queries per admin role' do
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

      other_role = create(:member_role, :admin, name: 'Other admin role')
      create(:ldap_admin_role_link, member_role: other_role, cn: 'other_group')
      create(:user_admin_role, admin_role: Authz::AdminRole.find(other_role.id))

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
    end
  end

  context 'when extract_admin_roles_from_member_roles is disabled', :enable_admin_mode do
    it 'does not add queries per admin role for usersCount' do
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: current_user) }

      other_role = create(:member_role, :admin, name: 'Other admin role')
      create(:user_member_role, member_role: other_role)

      expect { post_graphql(query, current_user: current_user) }.not_to exceed_query_limit(control)
    end
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL', :read_admin_role do
    let(:user) { current_user }
    let(:boundary_object) { :instance }
    let(:request) { post_graphql(query, token: { personal_access_token: pat }) }
  end
end
