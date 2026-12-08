# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::LogicalReplicationHeartbeatWorker, :geo, feature_category: :geo_replication do
  include EE::GeoHelpers

  let_it_be(:primary_node) { create(:geo_node, :primary) }
  let_it_be(:secondary_node) { create(:geo_node) }

  subject(:worker) { described_class.new }

  before do
    stub_current_geo_node(primary_node)
    stub_feature_flags(geo_postgresql_replication_agnostic: true)
  end

  it_behaves_like 'an idempotent worker' do
    it 'keeps a single heartbeat row' do
      perform_idempotent_work

      expect(Geo::LogicalReplicationHeartbeat.count).to eq(1)
    end
  end

  it 'uses until_executed deduplication strategy' do
    expect(described_class.get_deduplicate_strategy).to eq(:until_executed)
  end

  describe '#perform' do
    it 'refreshes the heartbeat' do
      expect(Geo::LogicalReplicationHeartbeat).to receive(:beat!)

      worker.perform
    end

    context 'on a secondary' do
      before do
        stub_current_geo_node(secondary_node)
      end

      it 'does not write the heartbeat' do
        expect(Geo::LogicalReplicationHeartbeat).not_to receive(:beat!)

        worker.perform
      end
    end

    context 'when logical replication is disabled' do
      before do
        stub_feature_flags(geo_postgresql_replication_agnostic: false)
      end

      it 'does not write the heartbeat' do
        expect(Geo::LogicalReplicationHeartbeat).not_to receive(:beat!)

        worker.perform
      end
    end

    context 'when the primary is in maintenance mode' do
      before do
        stub_maintenance_mode_setting(true)
      end

      # A planned failover waits for zero lag while maintenance mode is on.
      it 'still writes the heartbeat' do
        expect(Geo::LogicalReplicationHeartbeat).to receive(:beat!)

        worker.perform
      end
    end
  end
end
