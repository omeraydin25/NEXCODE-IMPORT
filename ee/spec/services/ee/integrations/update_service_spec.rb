# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Integrations::UpdateService, feature_category: :integrations do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }

  let(:attributes) { { api_key: 'new-key' } }

  subject(:execute) do
    described_class.new(current_user: user, integration: integration, attributes: attributes).execute
  end

  describe 'audit events' do
    context 'when the integration is created' do
      let(:integration) { build(:asana_integration, :group, group: group) }

      it 'records a created audit event' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(a_hash_including(name: 'integration_created', author: user, scope: group))

        expect(execute).to be_success
      end
    end

    context 'when the integration is updated' do
      let(:integration) { create(:asana_integration, :group, group: group) }

      it 'records an updated audit event' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit)
          .with(a_hash_including(name: 'integration_updated', author: user, scope: group))

        expect(execute).to be_success
      end

      context 'when the update fails' do
        let(:attributes) { { api_key: '' } }

        it 'does not record an audit event' do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          expect(execute).to be_error
        end
      end
    end
  end

  describe 'workforce sync on activation', feature_category: :value_stream_management do
    let_it_be(:workday_group) { create(:group) }

    let(:integration) { create(:workday_integration, group: workday_group, active: false) }
    let(:attributes) { { active: true } }

    before do
      stub_licensed_features(workforce_hierarchies: true)
    end

    it 'starts a sync when the update activates the integration' do
      expect(Workforce::SyncHierarchiesWorker).to receive(:perform_async).with(integration.id)

      expect(execute).to be_success
    end

    context 'when the integration was already active' do
      let(:integration) { create(:workday_integration, group: workday_group) }
      let(:attributes) { { client_id: 'another-client-id' } }

      it 'does not start a sync' do
        expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

        expect(execute).to be_success
      end
    end
  end
end
