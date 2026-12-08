# frozen_string_literal: true

require 'spec_helper'

# Database health back pressure end to end on real .tar.zst fixtures: while the health indicators
# say stop, the sync writes no versions and moves no year or cursor, and it resumes once they recover.
RSpec.describe PackageMetadata::PackageVersionSyncService, :use_clean_rails_memory_store_caching,
  feature_category: :software_composition_analysis do
  include_context 'with a fake package versions PDS'

  let(:snapshot_until) { 1_764_000_000 }
  let(:health_checks) { [] }

  around do |example|
    travel_to(Time.utc(2026, 12, 1, 12)) { example.run }
  end

  before do
    allow(described_class).to receive_messages(start_year: 2025, end_year: 2025)
    stub_const('PackageMetadata::DatabaseHealthStopSignal::CHECK_INTERVAL', 0)
    # A real signal, so the health check runs; its time budget never runs out here.
    allow(PackageMetadata::DatabaseHealthStopSignal).to receive(:new).and_call_original
    database_health(:normal)
  end

  def year_2025_shards
    [
      shard(0, version_line('a', '1.0.0', 1_740_000_000)),
      shard(1, version_line('b', '1.0.0', 1_740_000_000)),
      shard(2, version_line('c', '1.0.0', 1_740_000_000))
    ]
  end

  # @param states [Array<Symbol>] :normal or :stop for each health check in turn; the last one repeats
  def database_health(*states)
    allow(Gitlab::Database::HealthStatus).to receive(:evaluate) do |context|
      health_checks << context
      state = states.size > 1 ? states.shift : states.first
      signal_class = state == :stop ? Gitlab::Database::HealthStatus::Signals::Stop : Gitlab::Database::HealthStatus::Signals::Normal
      [signal_class.new(Gitlab::Database::HealthStatus::Indicators::WalRate, reason: "WAL rate #{state}")]
    end
  end

  shared_examples 'the database health back pressure' do
    it 'checks the health of the database holding the PMDB tables', :aggregate_failures do
      run_sync

      expect(health_checks.first).to have_attributes(tables: %w[pm_published_versions pm_snapshot_years])
      expect(health_checks.first.connection.load_balancer.name).to eq(:main)
    end

    it 'writes no versions and moves no year or cursor while the database is unhealthy', :aggregate_failures do
      database_health(:stop)

      run_sync

      expect(PackageMetadata::PublishedVersion.count).to eq(0)
      expect(year_states).to eq(2025 => 'pending')
      expect(cursor).to be_nil
      expect(downloads).to be_empty

      database_health(:normal)
      run_sync

      expect(year_states).to eq(2025 => 'done')
      expect(stored_dates.keys).to eq([%w[a 1.0.0], %w[b 1.0.0], %w[c 1.0.0]])
      expect(cursor.sequence).to eq(snapshot_until)
    end

    it 'applies no delta and keeps the cursor while the database is unhealthy', :aggregate_failures do
      run_sync
      pds_deltas['npm'] = [{ delta: snapshot_until + 100, lines: [version_line('a', '1.0.0', 1_740_000_100)] }]
      database_health(:stop)
      downloads.clear

      run_sync

      expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_000)
      expect(cursor.sequence).to eq(snapshot_until)
      expect(downloads).to be_empty

      database_health(:normal)
      run_sync

      expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_100)
      expect(cursor.sequence).to eq(snapshot_until + 100)
    end

    it 'stops at the next shard when the database turns unhealthy mid-year, keeping the committed shard',
      :aggregate_failures do
      # healthy before the registry, the year and shard 0; unhealthy before shard 1
      database_health(:normal, :normal, :normal, :stop)

      run_sync

      expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: 0)
      expect(stored_dates.keys).to eq([%w[a 1.0.0]])
      expect(cursor).to be_nil

      database_health(:normal)
      run_sync

      expect(year_states).to eq(2025 => 'done')
      expect(stored_dates.keys).to eq([%w[a 1.0.0], %w[b 1.0.0], %w[c 1.0.0]])
    end
  end

  context 'with pds storage' do
    let(:pds_years) { { 'npm' => [year_entry(2025, snapshot_until, year_2025_shards)] } }

    before do
      stub_registries('npm')
    end

    it_behaves_like 'the database health back pressure'
  end
end
