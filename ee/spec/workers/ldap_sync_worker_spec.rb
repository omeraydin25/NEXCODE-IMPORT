# frozen_string_literal: true

require 'spec_helper'

RSpec.describe LdapSyncWorker, feature_category: :system_access do
  subject { described_class.new }

  before do
    allow(Sidekiq.logger).to receive(:info)
    allow(Gitlab::Auth::Ldap::Config).to receive(:enabled?).and_return(true)

    create(:omniauth_user, provider: 'ldapmain')
  end

  describe '#perform' do
    context 'with the default license key' do
      it 'syncs all LDAP users' do
        expect(Gitlab::Auth::Ldap::Access).to receive(:allowed?)

        subject.perform
      end
    end

    context 'when an LDAP server cannot be reached' do
      let!(:second_ldapmain_user) { create(:omniauth_user, provider: 'ldapmain', extern_uid: 'uid=second,dc=example') }
      let!(:ldapsecondary_user) do
        create(:omniauth_user, provider: 'ldapsecondary', extern_uid: 'uid=third,dc=example')
      end

      before do
        allow(Gitlab::AppLogger).to receive(:warn)
        allow(Gitlab::Auth::Ldap::Access).to receive(:allowed?) do |user, _options|
          raise Gitlab::Auth::Ldap::ConnectionFailedError if user.ldap_identity.provider == 'ldapmain'

          true
        end
      end

      it 'asks for the connection failure instead of a denial' do
        subject.perform

        expect(Gitlab::Auth::Ldap::Access).to have_received(:allowed?)
          .with(anything, hash_including(raise_on_connection_failure: true)).at_least(:once)
      end

      it 'tries the unreachable provider once and still syncs the users of other providers', :aggregate_failures do
        subject.perform

        expect(Gitlab::Auth::Ldap::Access).to have_received(:allowed?).twice
        expect(Gitlab::Auth::Ldap::Access).to have_received(:allowed?).with(ldapsecondary_user, anything)
        expect(Gitlab::AppLogger).to have_received(:warn).with(hash_including(provider: 'ldapmain')).once
      end
    end

    context 'when the LDAP search fails for one user' do
      let!(:second_ldapmain_user) { create(:omniauth_user, provider: 'ldapmain', extern_uid: 'uid=second,dc=example') }

      before do
        allow(Gitlab::AppLogger).to receive(:warn)
        allow(Gitlab::Auth::Ldap::Access).to receive(:allowed?) do |user, _options|
          raise Gitlab::Auth::Ldap::LdapConnectionError unless user == second_ldapmain_user

          true
        end
      end

      it 'skips only that user', :aggregate_failures do
        subject.perform

        expect(Gitlab::Auth::Ldap::Access).to have_received(:allowed?).with(second_ldapmain_user, anything)
        expect(Gitlab::AppLogger).to have_received(:warn)
          .with(hash_including(message: 'Skipping LDAP sync for a user whose LDAP search failed', provider: 'ldapmain'))
      end
    end

    context 'without a license key' do
      before do
        License.destroy_all # rubocop: disable Cop/DestroyAll
      end

      it 'does not sync LDAP users' do
        expect(Gitlab::Auth::Ldap::Access).not_to receive(:allowed?)

        subject.perform
      end
    end
  end
end
