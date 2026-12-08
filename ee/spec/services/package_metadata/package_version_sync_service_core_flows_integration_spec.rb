# frozen_string_literal: true

require 'spec_helper'

# Core calendar-year sync flows end to end on real .tar.zst fixtures: a first sync of the years,
# resuming an interrupted year, applying deltas after the years, and replaying them after a late year.
RSpec.describe PackageMetadata::PackageVersionSyncService, :use_clean_rails_memory_store_caching,
  feature_category: :software_composition_analysis do
  include_context 'with a fake package versions PDS'

  let(:snapshot_until) { 1_764_000_000 }

  around do |example|
    travel_to(Time.utc(2026, 12, 1, 12)) { example.run }
  end

  before do
    allow(described_class).to receive(:start_year).and_return(2025)
  end

  def year_2025_shards
    [
      shard(0, version_line('a', '1.0.0', 1_740_000_000)),
      shard(1, version_line('b', '1.0.0', 1_740_000_000)),
      shard(2, version_line('c', '1.0.0', 1_740_000_000))
    ]
  end

  def year_2026_shards
    [shard(0, version_line('d', '1.0.0', 1_770_000_000))]
  end

  shared_examples 'the calendar-year sync flows' do
    it 'loads every year, writes each version with its date and creates the cursor at the cutoff',
      :aggregate_failures do
      run_sync

      expect(stored_dates).to eq(
        %w[a 1.0.0] => 1_740_000_000, %w[b 1.0.0] => 1_740_000_000, %w[c 1.0.0] => 1_740_000_000,
        %w[d 1.0.0] => 1_770_000_000
      )
      expect(year_states).to eq(2025 => 'done', 2026 => 'done')
      expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(chunk: 2,
        snapshot_until: snapshot_until)
      expect(cursor).to have_attributes(sequence: snapshot_until, chunk: 0, full_sync_target_sequence: nil)
    end

    it 'resumes an interrupted year after the last committed shard', :aggregate_failures do
      publish_corrupt_shard(2025, 1)
      expect { run_sync }.to raise_error(described_class::AllRegistriesFailedError)

      expect(year_states).to eq(2025 => 'loading', 2026 => 'done')
      expect(PackageMetadata::SnapshotYear.find_by(year: 2025).chunk).to eq(0)
      expect(stored_dates.keys).to eq([%w[a 1.0.0], %w[d 1.0.0]])
      expect(cursor.sequence).to eq(snapshot_until)

      publish_corrupt_shard(2025, 0) # re-reading shard 0 would fail the run again
      publish_shard(2025, 1)
      run_sync

      expect(year_states).to eq(2025 => 'done', 2026 => 'done')
      expect(stored_dates.keys).to eq([%w[a 1.0.0], %w[b 1.0.0], %w[c 1.0.0], %w[d 1.0.0]])
      expect(cursor.sequence).to eq(snapshot_until)
    end

    it 'applies the deltas after the years, updating the stored dates and moving the cursor',
      :aggregate_failures do
      run_sync
      pds_deltas['npm'] = [
        { delta: snapshot_until + 100, lines: [version_line('a', '1.0.0', 1_740_000_100)] },
        { delta: snapshot_until + 200, lines: [version_line('a', '1.0.0', 1_740_000_200),
          version_line('e', '1.0.0', 1_770_000_200)] }
      ]

      run_sync

      expect(stored_dates).to include(%w[a 1.0.0] => 1_740_000_200, %w[e 1.0.0] => 1_770_000_200)
      expect(cursor.sequence).to eq(snapshot_until + 200)
      expect(year_states).to eq(2025 => 'done', 2026 => 'done')
    end

    it 'replays the deltas after a late year, restoring the dates it overwrote', :aggregate_failures do
      pds_years['npm'] = [year_entry(2026, snapshot_until, year_2026_shards)]
      pds_not_published['npm'] = [2025]
      pds_deltas['npm'] = [{ delta: snapshot_until + 100, lines: [version_line('a', '1.0.0', 1_740_000_900)] }]
      2.times { run_sync }

      expect(year_states).to eq(2025 => 'missing', 2026 => 'done')
      expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_900)
      expect(cursor.sequence).to eq(snapshot_until + 100)

      travel 6.hours
      pds_years['npm'] = [year_entry(2025, snapshot_until + 50, year_2025_shards),
        year_entry(2026, snapshot_until, year_2026_shards)]
      run_sync

      expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_000)
      expect(year_states).to eq(2025 => 'replaying', 2026 => 'done')
      expect(cursor.sequence).to eq(snapshot_until + 50)

      run_sync

      expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_900)
      expect(cursor.sequence).to eq(snapshot_until + 100)

      run_sync

      expect(year_states).to eq(2025 => 'done', 2026 => 'done')
    end
  end

  context 'with pds storage' do
    let(:pds_years) do
      { 'npm' => [year_entry(2025, snapshot_until, year_2025_shards),
        year_entry(2026, snapshot_until, year_2026_shards)] }
    end

    before do
      stub_registries('npm')
    end

    def year_shard_url(year, index)
      entry = pds_years['npm'].find { |candidate| candidate[:year] == year }
      shard_url('npm', year, entry[:until], entry[:shards][index])
    end

    def publish_corrupt_shard(year, index)
      allow(Gitlab::HTTP).to receive(:get).with(year_shard_url(year, index), any_args)
        .and_return(http_response(200, 'not-a-valid-zstd-archive'))
    end

    def publish_shard(year, index)
      allow(Gitlab::HTTP).to receive(:get).with(year_shard_url(year, index), any_args) do |url, **options|
        fake_pds(url, options)
      end
    end

    it_behaves_like 'the calendar-year sync flows'
  end
end
