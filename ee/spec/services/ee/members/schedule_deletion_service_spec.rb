# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Members::ScheduleDeletionService, feature_category: :seat_cost_management do
  let_it_be(:namespace) { create(:group) }
  let_it_be(:owner) { create(:user, owner_of: namespace) }
  let_it_be(:user) { create(:user, developer_of: namespace) }
  let_it_be(:admin_bot) { Users::Internal.in_organization(namespace.organization).admin_bot }

  subject(:result) { described_class.new(namespace, user.id, scheduled_by).execute }

  shared_examples 'a removal blocked by the membership lock' do
    context 'when scheduled by an owner' do
      let(:scheduled_by) { owner }

      it 'returns an error and schedules nothing' do
        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq('User not authorized')
        expect(::Members::DeletionSchedule.count).to eq(0)
      end
    end

    # SCIM deprovisioning and dormant member removal schedule as the admin bot.
    context 'when scheduled by the admin bot' do
      let(:scheduled_by) { admin_bot }

      it 'schedules the deletion' do
        expect(result[:status]).to eq(:success)
        expect(::Members::DeletionSchedule.count).to eq(1)
      end
    end
  end

  context 'when memberships are locked to LDAP' do
    before do
      stub_application_setting(lock_memberships_to_ldap: true)
    end

    it_behaves_like 'a removal blocked by the membership lock'
  end

  context 'when memberships are locked to SAML' do
    before do
      stub_application_setting(lock_memberships_to_saml: true)
      stub_licensed_features(saml_group_sync: true, group_saml: true)
      allow(::Gitlab::Auth::GroupSaml::Config).to receive_messages(enabled?: true)
      create(:saml_provider, group: namespace, enabled: true)
    end

    it_behaves_like 'a removal blocked by the membership lock'
  end

  context 'when no lock is enabled' do
    let(:scheduled_by) { owner }

    it 'schedules the deletion' do
      expect(result[:status]).to eq(:success)
    end
  end
end
