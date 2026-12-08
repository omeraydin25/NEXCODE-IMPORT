# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataStore::SnapshotYears, feature_category: :software_composition_analysis do
  let(:cursor_attributes) { { data_type: 'package_versions', version_format: 'v3', purl_type: 'npm' } }

  def cursor
    PackageMetadata::Checkpoint.find_by(cursor_attributes)
  end

  describe '.ensure_pending' do
    subject(:ensure_pending) do
      described_class.ensure_pending(data_type: 'package_versions', purl_types: %w[npm pypi], years: 2025..2026)
    end

    it 'adds a pending row per registry and year', :aggregate_failures do
      ensure_pending

      expect(PackageMetadata::SnapshotYear.pluck(:purl_type, :year, :state, :data_type)).to match_array([
        ['npm', 2025, 'pending', 'package_versions'], ['npm', 2026, 'pending', 'package_versions'],
        ['pypi', 2025, 'pending', 'package_versions'], ['pypi', 2026, 'pending', 'package_versions']
      ])
      expect(PackageMetadata::SnapshotYear.pluck(:created_at)).to all(be_present)
    end

    it 'keeps existing rows and adds only the missing ones', :aggregate_failures do
      done = create(:pm_snapshot_year, purl_type: :npm, year: 2025, state: :done, snapshot_until: 1)

      expect { 2.times { ensure_pending } }.to change { PackageMetadata::SnapshotYear.count }.from(1).to(4)
      expect(done.reload).to be_done
    end

    it 'does nothing without registries' do
      expect { described_class.ensure_pending(data_type: 'package_versions', purl_types: [], years: 2025..2026) }
        .not_to change { PackageMetadata::SnapshotYear.count }
    end
  end

  describe '.start' do
    it 'marks the year loading from its first shard with the cutoff and the shard count', :aggregate_failures do
      row = create(:pm_snapshot_year, state: :missing, chunk: 3, shard_count: 64, next_retry_at: 1.hour.ago)

      described_class.start(row, snapshot_until: 1_764_000_000, shard_count: 128)

      expect(row.reload).to have_attributes(state: 'loading', chunk: nil, snapshot_until: 1_764_000_000,
        shard_count: 128, next_retry_at: nil)
    end
  end

  describe '.load_chunk' do
    let(:row) { create(:pm_snapshot_year, state: :loading, snapshot_until: 1, chunk: 0) }

    it 'records the chunk with the writes in the block', :aggregate_failures do
      described_class.load_chunk(row, 1) { create(:pm_package) }

      expect(row.reload.chunk).to eq(1)
      expect(PackageMetadata::Package.count).to eq(1)
    end

    it 'rolls back the writes and the chunk together when the block fails', :aggregate_failures do
      expect do
        described_class.load_chunk(row, 1) do
          create(:pm_package)
          raise ArgumentError, 'crash after the rows'
        end
      end.to raise_error(ArgumentError)

      expect(row.reload.chunk).to eq(0)
      expect(PackageMetadata::Package.count).to eq(0)
    end
  end

  describe '.finish' do
    let(:row) { create(:pm_snapshot_year, state: :loading, snapshot_until: 1_764_000_000, chunk: 1) }

    subject(:finish) { described_class.finish(row, **cursor_attributes) }

    it 'marks the year done and creates the cursor at its cutoff', :aggregate_failures do
      freeze_time do
        expect(finish).to eq('done')

        expect(row.reload).to have_attributes(state: 'done', completed_at: Time.current)
        expect(cursor).to have_attributes(sequence: 1_764_000_000, chunk: 0, full_sync_target_sequence: nil)
      end
    end

    it 'keeps a cursor that is behind the cutoff', :aggregate_failures do
      create(:pm_checkpoint, **cursor_attributes, sequence: 1_700_000_000, chunk: 4)

      expect(finish).to eq('done')
      expect(cursor).to have_attributes(sequence: 1_700_000_000, chunk: 4)
    end

    it 'moves a cursor that is ahead back to the cutoff and replays the year', :aggregate_failures do
      create(:pm_checkpoint, **cursor_attributes, sequence: 1_770_000_000, chunk: 4)

      expect(finish).to eq('replaying')
      expect(row.reload).to be_replaying
      expect(cursor).to have_attributes(sequence: 1_764_000_000, chunk: 0)
    end

    it 'replays a year of the same cutoff while another year of the registry replays', :aggregate_failures do
      create(:pm_checkpoint, **cursor_attributes, sequence: 1_764_000_000, chunk: 0)
      create(:pm_snapshot_year, state: :replaying, snapshot_until: 1_764_000_000)
      create(:pm_snapshot_year, purl_type: :pypi, state: :replaying, snapshot_until: 1_764_000_000)

      expect(finish).to eq('replaying')
      expect(cursor.sequence).to eq(1_764_000_000)
    end

    it 'finishes a year when only another registry replays' do
      create(:pm_checkpoint, **cursor_attributes, sequence: 1_764_000_000, chunk: 0)
      create(:pm_snapshot_year, purl_type: :pypi, state: :replaying, snapshot_until: 1_764_000_000)

      expect(finish).to eq('done')
    end

    it 'rolls back the cursor when the year write fails', :aggregate_failures do
      create(:pm_checkpoint, **cursor_attributes, sequence: 1_770_000_000, chunk: 4)
      allow(row).to receive(:update!).and_raise(ActiveRecord::StatementInvalid)

      expect { finish }.to raise_error(ActiveRecord::StatementInvalid)
      expect(cursor).to have_attributes(sequence: 1_770_000_000, chunk: 4)
      expect(row.reload).to be_loading
    end

    it 'locks an existing cursor row', :lock_recorder do
      checkpoint = create(:pm_checkpoint, **cursor_attributes, sequence: 1_700_000_000, chunk: 4)

      expect { finish }.to lock_rows(checkpoint => 'FOR UPDATE')
    end
  end

  describe '.mark_missing' do
    it 'marks the years missing until the retry time', :aggregate_failures do
      rows = [create(:pm_snapshot_year, state: :loading, chunk: 2, snapshot_until: 1, shard_count: 128),
        create(:pm_snapshot_year)]
      other = create(:pm_snapshot_year)
      retry_at = 6.hours.from_now.round

      described_class.mark_missing(rows, retry_at: retry_at)

      expect(rows.map(&:reload)).to all(have_attributes(state: 'missing', next_retry_at: retry_at, chunk: nil,
        snapshot_until: nil, shard_count: nil))
      expect(other.reload).to be_pending
    end
  end

  describe '.finish_replays' do
    it 'marks the registry replaying years done', :aggregate_failures do
      replaying = create(:pm_snapshot_year, state: :replaying)
      other_registry = create(:pm_snapshot_year, purl_type: :pypi, state: :replaying)
      loading = create(:pm_snapshot_year, state: :loading)

      described_class.finish_replays(data_type: 'package_versions', purl_type: 'npm')

      expect(replaying.reload).to be_done
      expect(other_registry.reload).to be_replaying
      expect(loading.reload).to be_loading
    end

    it 'keeps the replaying years of another data type of the registry' do
      other_data_type = create(:pm_snapshot_year, data_type: :licenses, state: :replaying)

      described_class.finish_replays(data_type: 'package_versions', purl_type: 'npm')

      expect(other_data_type.reload).to be_replaying
    end
  end
end
