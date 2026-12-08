# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::TenantSyncService, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:integration) { create(:workday_integration, group: group) }
  let(:run) { ServiceResponse.success(payload: { matched: 2 }) }

  subject(:execute) { described_class.new(integration).execute }

  before do
    stub_licensed_features(workforce_hierarchies: true)
    allow_next_instance_of(Workforce::Sync::RunService) do |service|
      allow(service).to receive(:execute).and_return(run)
    end
  end

  it 'runs the sync of the hierarchy from the Workday source' do
    expect_next_instance_of(Workforce::Sync::RunService, kind_of(Workforce::Hierarchy),
      source: kind_of(Workforce::Sources::Workday)) do |service|
      expect(service).to receive(:execute).and_return(run)
    end

    expect(execute.payload).to include(hierarchy: Workforce::Hierarchy.find_by(integration: integration), run: run)
  end

  context 'when the run fails' do
    let(:run) { ServiceResponse.error(message: 'The workforce hierarchy sync failed', reason: :source_failed) }

    it 'returns the failed run' do
      expect(execute).to be_success
      expect(execute.payload[:run].reason).to eq(:source_failed)
    end
  end

  context 'when the run raises' do
    before do
      allow_next_instance_of(Workforce::Sync::RunService) do |service|
        allow(service).to receive(:execute).and_raise(ActiveRecord::StatementInvalid)
      end
    end

    it 'raises, so Sidekiq retries' do
      expect { execute }.to raise_error(ActiveRecord::StatementInvalid)
    end
  end

  it 'creates the hierarchy of the tenant on the first sync' do
    expect { execute }.to change { Workforce::Hierarchy.count }.by(1)

    hierarchy = execute.payload[:hierarchy]

    expect(execute).to be_success
    expect(hierarchy).to have_attributes(integration: integration, group: group)
    expect(hierarchy).to be_last_sync_status_never_run
  end

  it 'reuses the hierarchy on later syncs' do
    hierarchy = execute.payload[:hierarchy]

    expect { described_class.new(integration).execute }.not_to change { Workforce::Hierarchy.count }
    expect(described_class.new(integration).execute.payload[:hierarchy]).to eq(hierarchy)
  end

  shared_examples 'an unavailable integration' do
    it 'does nothing' do
      expect { execute }.not_to change { Workforce::Hierarchy.count }
      expect(execute.reason).to eq(:unavailable)
    end
  end

  context 'when the integration is inactive' do
    before do
      integration.update!(active: false)
    end

    it_behaves_like 'an unavailable integration'
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(workday_integration: false)
    end

    it_behaves_like 'an unavailable integration'
  end

  context 'when the licensed feature is not available' do
    before do
      stub_licensed_features(workforce_hierarchies: false)
    end

    it_behaves_like 'an unavailable integration'
  end

  context 'when the group is no longer top-level, as after a transfer' do
    let(:integration) { create(:workday_integration, group: create(:group)) }

    before do
      integration.group.update_column(:parent_id, create(:group).id)
      integration.reload
    end

    it_behaves_like 'an unavailable integration'
  end
end
