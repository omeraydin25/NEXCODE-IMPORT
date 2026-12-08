# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::TriggerService, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }

  subject(:execute) { described_class.new(integration).execute }

  before do
    stub_licensed_features(workforce_hierarchies: true)
  end

  it 'starts a sync' do
    expect(Workforce::SyncHierarchiesWorker).to receive(:perform_async).with(integration.id)

    expect(execute).to be_success
  end

  shared_examples 'an unavailable integration' do
    it 'returns an error and starts nothing' do
      expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

      expect(execute).to be_error
    end
  end

  context 'when the integration is inactive' do
    before do
      integration.update!(active: false)
    end

    it_behaves_like 'an unavailable integration'
  end

  context 'when the integration is not saved' do
    let(:integration) { build(:workday_integration, group: create(:group)) }

    it 'returns an error' do
      expect(execute).to be_error
    end
  end

  context 'when the licensed feature is not available' do
    before do
      stub_licensed_features(workforce_hierarchies: false)
    end

    it_behaves_like 'an unavailable integration'
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(workday_integration: false)
    end

    it_behaves_like 'an unavailable integration'
  end

  describe '.execute_on_activation' do
    let_it_be(:other_group) { create(:group) }

    subject(:execute_on_activation) { described_class.execute_on_activation(saved_integration) }

    context 'when the save activated the integration' do
      let(:saved_integration) { create(:workday_integration, group: other_group, active: false) }

      before do
        saved_integration.update!(active: true)
      end

      it 'starts a sync' do
        expect(Workforce::SyncHierarchiesWorker).to receive(:perform_async).with(saved_integration.id)

        expect(execute_on_activation).to be_success
      end

      it 'starts a sync when the tenant already has a hierarchy' do
        create(:workforce_hierarchy, group: other_group, integration: saved_integration)

        expect(Workforce::SyncHierarchiesWorker).to receive(:perform_async).with(saved_integration.id)

        execute_on_activation
      end
    end

    context 'when the save did not activate the integration' do
      let(:saved_integration) { create(:workday_integration, group: other_group) }

      before do
        saved_integration.reload.update!(client_id: 'another-client-id')
      end

      it 'does nothing' do
        expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

        expect(execute_on_activation).to be_nil
      end
    end

    context 'with another integration' do
      let(:saved_integration) { create(:asana_integration, :group, group: other_group) }

      it 'does nothing' do
        expect(Workforce::SyncHierarchiesWorker).not_to receive(:perform_async)

        expect(execute_on_activation).to be_nil
      end
    end
  end
end
