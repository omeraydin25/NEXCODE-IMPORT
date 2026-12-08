# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Members::AdminRolesFinder, feature_category: :system_access do
  let_it_be(:member_role_standard) { create(:member_role, :instance, name: 'Instance role') }
  let_it_be(:member_role_admin) { create(:member_role, :admin, :instance, name: 'Admin role') }
  let_it_be(:current_user, freeze: false) { create(:admin) }
  let(:params) { {} }

  subject(:find_member_roles) { described_class.new(current_user, params).execute }

  before do
    stub_licensed_features(custom_roles: true)
  end

  context 'when on self-managed' do
    context 'when the user is an admin' do
      it 'returns only admin member roles', :enable_admin_mode do
        expect(find_member_roles).to eq([member_role_admin])
      end
    end

    context 'when the user is not an admin' do
      it 'returns an empty array' do
        expect(find_member_roles).to be_empty
      end
    end
  end

  context 'when extract_admin_roles_from_member_roles is enabled' do
    # The sync trigger copies admin member roles into admin_roles with the same id.
    let(:admin_role) { Authz::AdminRole.find(member_role_admin.id) }

    before do
      stub_feature_flags(extract_admin_roles_from_member_roles: true)
    end

    it 'returns admin roles from admin_roles', :enable_admin_mode do
      expect(find_member_roles).to eq([admin_role])
    end

    context 'when the user is not an admin' do
      it 'returns an empty array' do
        expect(find_member_roles).to be_empty
      end
    end

    context 'without the custom_roles license', :enable_admin_mode do
      before do
        stub_licensed_features(custom_roles: false)
      end

      it 'returns an empty array' do
        expect(find_member_roles).to be_empty
      end
    end

    context 'with an id param', :enable_admin_mode do
      let_it_be(:other_admin_role) { create(:member_role, :admin, :instance, name: 'Other admin role') }

      let(:params) { { id: [member_role_admin.id] } }

      it 'returns only that admin role' do
        expect(find_member_roles).to eq([admin_role])
      end
    end

    context 'with sort params', :enable_admin_mode do
      let_it_be(:other_admin_role) { create(:member_role, :admin, :instance, name: 'Another admin role') }

      let(:params) { { order_by: :name, sort: :desc } }

      it 'sorts admin roles' do
        expect(find_member_roles.map(&:name)).to eq(['Another admin role', 'Admin role'])
      end
    end

    context 'with from_member_roles', :enable_admin_mode do
      let(:params) { { from_member_roles: true } }

      it 'returns admin member roles' do
        expect(find_member_roles).to eq([member_role_admin])
      end
    end
  end

  context 'when on SaaS', :saas_gitlab_com_subscriptions do
    it 'returns only admin member roles', :enable_admin_mode do
      expect(find_member_roles).to eq([member_role_admin])
    end

    context 'with parent param' do
      let_it_be(:group) { create(:group) }

      let(:params) { { parent: group } }

      it 'returns an empty array', :enable_admin_mode do
        expect(find_member_roles).to be_empty
      end
    end
  end
end
