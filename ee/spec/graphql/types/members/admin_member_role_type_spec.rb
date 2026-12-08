# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['AdminMemberRole'], :enable_admin_mode, feature_category: :system_access do
  include GraphqlHelpers

  let(:fields) do
    %w[description id name enabledPermissions usersCount editPath detailsPath createdAt ldapAdminRoleLinks]
  end

  let_it_be(:admin) { create(:admin) }
  let_it_be(:role) { create(:member_role, :admin) }

  before do
    stub_licensed_features(custom_roles: true)
  end

  specify { expect(described_class.graphql_name).to eq('AdminMemberRole') }

  specify { expect(described_class).to have_graphql_fields(fields) }

  describe 'id' do
    it 'returns the MemberRole global ID' do
      expect(resolve_field(:id, role, current_user: admin).to_s).to eq(role.to_global_id.to_s)
    end
  end

  describe 'users count' do
    it 'returns 0 when there are no assigned users' do
      expect(batch_sync { resolve_field(:users_count, role, current_user: admin) }).to eq(0)
    end

    it 'returns 2 when there are assigned users' do
      user1 = create(:user)
      user2 = create(:user)
      create(:user_member_role, member_role: role, user: user1)
      create(:user_member_role, member_role: role, user: user2)

      expect(batch_sync { resolve_field(:users_count, role, current_user: admin) }).to eq(2)
    end
  end

  describe 'enabled permissions' do
    it 'returns the enabled admin permissions' do
      expect(resolve_field(:enabled_permissions, role, current_user: admin).items)
        .to eq(role.enabled_admin_permissions.keys)
    end
  end

  context 'with an Authz::AdminRole' do
    # The sync trigger copies the admin member role into admin_roles with the same id.
    let_it_be(:admin_role) { Authz::AdminRole.find(role.id) }

    it 'returns the MemberRole global ID' do
      expect(resolve_field(:id, admin_role, current_user: admin).to_s).to eq(role.to_global_id.to_s)
    end

    it 'counts users assigned in user_admin_roles' do
      create(:user_admin_role, admin_role: admin_role)

      expect(batch_sync { resolve_field(:users_count, admin_role, current_user: admin) }).to eq(1)
    end

    it 'returns the enabled permissions' do
      expect(resolve_field(:enabled_permissions, admin_role, current_user: admin).items)
        .to eq(admin_role.enabled_permissions.keys)
    end
  end
end
