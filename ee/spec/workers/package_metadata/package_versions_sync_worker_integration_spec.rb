# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::PackageVersionsSyncWorker, 'against a fake PDS', :clean_gitlab_redis_shared_state,
  :use_clean_rails_memory_store_caching, feature_category: :software_composition_analysis do
  include_context 'with a fake package versions PDS'

  let(:pds_base) { PackageMetadata::SyncConfiguration::Location.package_versions_pds_endpoint }
  let(:snapshot_until) { 1_764_000_000 }
  let(:pds_years) do
    {
      'npm' => [
        year_entry(2025, snapshot_until, [shard(0, version_line('left-pad', '1.0.0', 1_740_000_000))]),
        year_entry(2026, snapshot_until, [shard(0, version_line('lodash', '4.17.21', 1_770_000_000)),
          shard(1, version_line('react', '19.0.0', 1_770_000_000))])
      ]
    }
  end

  let(:pds_deltas) do
    { 'npm' => [{ delta: snapshot_until + 600, lines: [version_line('react', '19.0.1', 1_764_000_500)] }] }
  end

  around do |example|
    travel_to(Time.utc(2026, 12, 1, 12)) { example.run }
  end

  before do
    stub_application_setting(package_metadata_purl_types: [Enums::Sbom.purl_types[:npm]])
    allow(PackageMetadata::PackageVersionSyncService).to receive(:start_year).and_return(2025)
    allow(Gitlab).to receive(:com?).and_return(true)
    allow(signal).to receive(:stop?).and_return(false)
  end

  def perform
    described_class.new.perform
  end

  it 'fills pm_published_versions from the yearly snapshots, then resumes from the cursor', :aggregate_failures do
    perform

    expect(stored_versions).to eq([%w[left-pad 1.0.0], %w[lodash 4.17.21], %w[react 19.0.0]])
    expect(year_states).to eq(2025 => 'done', 2026 => 'done')
    expect(cursor.sequence).to eq(snapshot_until)

    perform

    expect(pds_calls[:delta]).to eq([["npm:#{snapshot_until}"]])
    expect(stored_versions).to include(%w[react 19.0.1])
    expect(cursor.sequence).to eq(snapshot_until + 600)
    expect(all_calls('npm')).to eq([
      { purl_type: 'npm', start_year: 2026, end_year: 2026 },
      { purl_type: 'npm', start_year: 2025, end_year: 2025 }
    ])
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(sync_package_versions: false)
    end

    it 'calls PDS for nothing and writes nothing', :aggregate_failures do
      perform

      expect(Gitlab::HTTP).not_to have_received(:get)
      expect(PackageMetadata::SnapshotYear.count).to eq(0)
      expect(PackageMetadata::PublishedVersion.count).to eq(0)
      expect(PackageMetadata::Checkpoint.count).to eq(0)
    end
  end
end
