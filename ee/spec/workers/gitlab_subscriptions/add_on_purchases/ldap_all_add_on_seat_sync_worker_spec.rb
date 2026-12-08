# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::AddOnPurchases::LdapAllAddOnSeatSyncWorker, feature_category: :seat_cost_management do
  include LdapHelpers

  let(:worker) { described_class.new }

  describe '#perform' do
    context 'when LDAP is disabled' do
      before do
        allow(Gitlab::Auth::Ldap::Config).to receive(:enabled?).and_return(false)
      end

      it 'does not process any users' do
        expect(User).not_to receive(:ldap)
        worker.perform
      end
    end

    context 'when no active Duo add-on purchase exists' do
      before do
        allow(Gitlab::Auth::Ldap::Config).to receive(:enabled?).and_return(true)
      end

      it 'does not process any users' do
        expect(User).not_to receive(:ldap)
        worker.perform
      end
    end

    context 'when LDAP is enabled and active add-on purchase exists' do
      let(:user1) { create(:omniauth_user, :ldap, extern_uid: 'uid=user1,ou=people,dc=example,dc=com') }
      let(:user2) { create(:omniauth_user, :ldap, extern_uid: 'uid=user2,ou=people,dc=example,dc=com') }
      let(:user3) { create(:omniauth_user, :ldap, extern_uid: 'uid=user3,ou=people,dc=example,dc=com') }

      let_it_be(:add_on_purchase) { create(:gitlab_subscription_add_on_purchase, :self_managed, :duo_pro, quantity: 3) }

      let(:bulk_assign_service) { instance_double(GitlabSubscriptions::Duo::BulkAssignService) }
      let(:bulk_unassign_service) { instance_double(GitlabSubscriptions::Duo::BulkUnassignService) }
      let(:provider) { 'ldapmain' }
      let(:group_cn) { 'duo_group' }
      let(:duo_add_on_groups) { [group_cn] }

      before do
        allow(Gitlab::Auth::Ldap::Config).to receive_messages(
          enabled?: true,
          providers: [provider]
        )

        fake_proxy = fake_ldap_sync_proxy(provider)
        allow(fake_proxy).to receive(:dns_for_group_cn).with(group_cn)
          .and_return(['uid=user1,ou=people,dc=example,dc=com', 'uid=user2,ou=people,dc=example,dc=com'])

        stub_ldap_config(duo_add_on_groups: [group_cn])
      end

      context 'when duo_add_on_groups is not configured' do
        before do
          stub_ldap_config(duo_add_on_groups: [])
        end

        it 'does not process any users' do
          expect(GitlabSubscriptions::Duo::BulkAssignService).not_to receive(:new)
          expect(GitlabSubscriptions::Duo::BulkUnassignService).not_to receive(:new)

          worker.perform
        end
      end

      context 'when duo_add_on_groups is nil' do
        before do
          stub_ldap_config(duo_add_on_groups: nil)
        end

        it 'does not process any users' do
          expect(GitlabSubscriptions::Duo::BulkAssignService).not_to receive(:new)
          expect(GitlabSubscriptions::Duo::BulkUnassignService).not_to receive(:new)

          worker.perform
        end
      end

      context 'when processing users for assignment and removal' do
        it 'processes users and calls bulk services for assignment and removal' do
          expect(GitlabSubscriptions::Duo::BulkAssignService).to receive(:new)
            .with(add_on_purchase: add_on_purchase, user_ids: [user1.id, user2.id])
            .and_return(bulk_assign_service)
          expect(bulk_assign_service).to receive(:execute)

          expect(GitlabSubscriptions::Duo::BulkUnassignService).to receive(:new)
            .with(add_on_purchase: add_on_purchase, user_ids: [user3.id])
            .and_return(bulk_unassign_service)
          expect(bulk_unassign_service).to receive(:execute)

          worker.perform
        end

        it 'keeps earlier seat changes and stops before the next batch when a removal fails' do
          create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: add_on_purchase, user: user3)

          ldap_users = User.ldap
          allow(User).to receive(:ldap).and_return(ldap_users)
          allow(ldap_users).to receive(:each_batch).and_yield([user1]).and_yield([user3]).and_yield([user2])

          allow(GitlabSubscriptions::Duo::BulkUnassignService).to receive(:new)
            .with(add_on_purchase: add_on_purchase, user_ids: [user3.id]).and_return(bulk_unassign_service)
          allow(bulk_unassign_service).to receive(:execute).and_raise(ActiveRecord::RecordInvalid)

          expect { worker.perform }.to raise_error(ActiveRecord::RecordInvalid)
          expect(add_on_purchase.assigned_users.pluck(:user_id)).to contain_exactly(user1.id, user3.id)
        end
      end

      context 'when no users need assignment or removal' do
        before do
          User.ldap.delete_all
        end

        it 'does not call bulk services' do
          expect(GitlabSubscriptions::Duo::BulkAssignService).not_to receive(:new)
          expect(GitlabSubscriptions::Duo::BulkUnassignService).not_to receive(:new)

          worker.perform
        end
      end

      context 'with multiple LDAP providers' do
        let(:provider2) { 'ldapsecond' }
        let(:providers) { [provider, provider2] }

        let(:user1) do
          create(:omniauth_user, :ldap, provider: provider,
            extern_uid: 'uid=user1,ou=people,dc=provider1,dc=com')
        end

        let(:user2) do
          create(:omniauth_user, :ldap, provider: provider2,
            extern_uid: 'uid=user2,ou=people,dc=provider2,dc=com')
        end

        before do
          allow(Gitlab::Auth::Ldap::Config).to receive_messages(
            enabled?: true,
            providers: providers
          )

          fake_proxy = fake_ldap_sync_proxy(provider)
          allow(fake_proxy).to receive(:dns_for_group_cn).with(group_cn)
            .and_return(['uid=user1,ou=people,dc=provider1,dc=com'])

          fake_proxy_2 = fake_ldap_sync_proxy(provider2)
          allow(fake_proxy_2).to receive(:dns_for_group_cn).with(group_cn)
            .and_return(['uid=user2,ou=people,dc=provider2,dc=com'])

          stub_ldap_config(duo_add_on_groups: [group_cn])
        end

        it 'processes users from all LDAP providers correctly' do
          expect(GitlabSubscriptions::Duo::BulkAssignService).to receive(:new)
            .with(add_on_purchase: add_on_purchase, user_ids: [user1.id, user2.id])
            .and_return(bulk_assign_service)
          expect(bulk_assign_service).to receive(:execute)

          expect(GitlabSubscriptions::Duo::BulkUnassignService).to receive(:new)
            .with(add_on_purchase: add_on_purchase, user_ids: [user3.id])
            .and_return(bulk_unassign_service)
          expect(bulk_unassign_service).to receive(:execute)

          worker.perform
        end

        context 'when no providers have duo_add_on_groups configured' do
          before do
            stub_ldap_config(duo_add_on_groups: [], provider: provider)
            stub_ldap_config(duo_add_on_groups: nil, provider: provider2)
          end

          it 'does not process any users' do
            expect(::EE::Gitlab::Auth::Ldap::Sync::Proxy).not_to receive(:open)
            expect(GitlabSubscriptions::Duo::BulkAssignService).not_to receive(:new)
            expect(GitlabSubscriptions::Duo::BulkUnassignService).not_to receive(:new)

            worker.perform
          end
        end
      end

      context 'when LDAP groups exist but return no members' do
        before do
          fake_proxy = fake_ldap_sync_proxy(provider)
          allow(fake_proxy).to receive(:dns_for_group_cn).with(group_cn).and_return([])
        end

        it 'does not process any users when no members found' do
          expect(GitlabSubscriptions::Duo::BulkAssignService).not_to receive(:new)
          expect(GitlabSubscriptions::Duo::BulkUnassignService).not_to receive(:new)

          worker.perform
        end
      end
    end
  end
end
