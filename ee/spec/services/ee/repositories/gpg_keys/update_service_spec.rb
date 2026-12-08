# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Repositories::GpgKeys::UpdateService, feature_category: :source_code_management do
  let_it_be(:user) { create(:user) }

  let(:new_key) { GpgHelpers::User1.public_key_with_extra_signing_key }
  let!(:gpg_key) { create(:gpg_key, user: user, key: GpgHelpers::User1.public_key) }

  subject(:execute) { described_class.new(gpg_key, current_user: user, params: { key: new_key }).execute }

  describe '#execute' do
    context 'when licensed' do
      before do
        stub_licensed_features(admin_audit_log: true, audit_events: true, extended_audit_events: true)
      end

      it 'records an audit event with what the update added', :aggregate_failures do
        expect { execute }.to change { AuditEventReader.count }.by(1)

        expect(AuditEventReader.last).to have_attributes(
          author: user,
          entity_id: user.id,
          target_id: gpg_key.id,
          target_type: 'GpgKey',
          details: include(
            custom_message: 'Updated GPG key',
            event_name: 'update_gpg_key',
            fingerprint: GpgHelpers::User1.fingerprint,
            added_subkey_fingerprints: ['B549163445E929C75BE33C7EE481AAC4D2E3AE11']
          )
        )
      end

      context 'when the new version holds nothing new' do
        let(:new_key) { GpgHelpers::User1.public_key }

        it 'records no audit event' do
          expect { execute }.not_to change { AuditEventReader.count }
        end
      end

      context 'when the update is refused' do
        let(:new_key) { GpgHelpers::User2.public_key }

        it 'records no audit event' do
          expect { execute }.not_to change { AuditEventReader.count }
        end
      end
    end

    context 'when unlicensed' do
      before do
        stub_licensed_features(admin_audit_log: false, audit_events: false, extended_audit_events: false)
      end

      it 'updates the key and records no audit event', :aggregate_failures do
        expect { expect(execute.payload[:updated]).to be(true) }.not_to change { AuditEventReader.count }
      end
    end
  end
end
