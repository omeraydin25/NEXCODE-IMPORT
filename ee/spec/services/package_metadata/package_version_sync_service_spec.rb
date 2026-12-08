# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::PackageVersionSyncService, :use_clean_rails_memory_store_caching, feature_category: :software_composition_analysis do
  include_context 'with a fake package versions PDS'

  let(:snapshot_until) { 1_764_000_000 }
  let(:start_year) { 2025 }

  around do |example|
    travel_to(Time.utc(2026, 12, 1, 12)) { example.run }
  end

  before do
    stub_registries('npm')
    allow(described_class).to receive(:start_year).and_return(start_year)
    allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
    allow(Gitlab::AppJsonLogger).to receive(:warn).and_call_original
    allow(Gitlab::AppJsonLogger).to receive(:error).and_call_original
  end

  def two_years(until_value = snapshot_until)
    [
      year_entry(2025, until_value, [shard(0, version_line('a', '1.0.0', 1_740_000_000)),
        shard(1, version_line('b', '1.0.0', 1_740_000_000))]),
      year_entry(2026, until_value, [shard(0, version_line('c', '1.0.0', 1_770_000_000)),
        shard(1, version_line('d', '1.0.0', 1_770_000_000))])
    ]
  end

  def delta(at, *lines)
    { delta: at, lines: lines }
  end

  def year_queries(*years)
    years.map { |year| { purl_type: 'npm', start_year: year, end_year: year } }
  end

  def snapshot_cached?(year)
    Rails.cache.exist?(['package_metadata', 'package_versions', 'snapshot_year', pds_base, 'npm', year])
  end

  describe 'class settings' do
    it 'names the dataset and sizes the run within the lease', :aggregate_failures do
      expect(described_class.data_type).to eq('package_versions')
      expect(described_class.log_event).to eq('package_version_sync')
      expect(described_class.max_lease_length).to eq(22.minutes)
      expect(described_class.max_sync_duration).to be < described_class.max_lease_length
      expect(described_class.throttle_rate).to eq(0.1.seconds)
      expect(described_class.ingest_slice_size).to eq(PackageMetadata::DataStore::PackageVersions::MAX_ROWS_PER_STATEMENT)
      expect(PackageMetadata::Ingestion::Sync.lease_timeout('package_versions')).to eq(22.minutes)
    end

    it 'starts in 2016 and ends in the current year', :aggregate_failures do
      allow(described_class).to receive(:start_year).and_call_original

      expect(described_class.start_year).to eq(2016)
      expect(described_class.end_year).to eq(2026)
    end
  end

  describe '.execute' do
    context 'on a first sync of two years with two shards each' do
      let(:pds_years) { { 'npm' => two_years } }

      it 'loads every shard newest year first, finishes both years and creates the cursor at the cutoff',
        :aggregate_failures do
        run_sync

        expect(year_states).to eq(2025 => 'done', 2026 => 'done')
        expect(PackageMetadata::SnapshotYear.pluck(:shard_count)).to eq([2, 2])
        expect(cursor).to have_attributes(sequence: snapshot_until, chunk: 0)
        expect(stored_versions).to eq([%w[a 1.0.0], %w[b 1.0.0], %w[c 1.0.0], %w[d 1.0.0]])
        expect(all_calls('npm')).to eq(year_queries(2026, 2025))
        expect(downloads.size).to eq(4)
      end

      it 'keeps the cached answer of a loading year and clears it once the year finishes', :aggregate_failures do
        run_sync(downloads_budget: 3)

        expect(year_states).to eq(2025 => 'loading', 2026 => 'done')
        expect(snapshot_cached?(2026)).to be(false)
        expect(snapshot_cached?(2025)).to be(true)

        run_sync

        expect(year_states).to eq(2025 => 'done', 2026 => 'done')
        expect(snapshot_cached?(2025)).to be(false)
      end

      it 'pauses once after each shard commits, outside its transaction', :aggregate_failures do
        stub_env('PM_SYNC_IN_DEV', 'false')
        connection = PackageMetadata::SnapshotYear.connection
        outside = connection.open_transactions
        pauses = []
        allow_next_instance_of(described_class) do |service|
          allow(service).to receive(:sleep) { |seconds| pauses << [seconds, connection.open_transactions] }
        end

        run_sync

        expect(pauses).to eq([[0.1.seconds, outside]] * 4)
      end

      it 'logs the completion with the shard, year and skipped-line counts' do
        run_sync

        expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
          event: 'package_version_sync', phase: 'years_completed', purl_type: 'npm',
          shards_loaded: 4, years_finished: 2, skipped_lines: 0
        ))
      end
    end

    context 'when the time runs out between shards' do
      let(:pds_years) do
        {
          'npm' => [
            year_entry(2025, snapshot_until, (0..2).map { |i| shard(i, version_line("a#{i}", '1.0.0', 1)) }),
            year_entry(2026, snapshot_until, (0..2).map { |i| shard(i, version_line("b#{i}", '1.0.0', 1)) })
          ]
        }
      end

      it 'resumes each year at the shard after the last loaded one, across runs', :aggregate_failures do
        run_sync(downloads_budget: 2)

        expect(PackageMetadata::SnapshotYear.find_by(year: 2026)).to have_attributes(state: 'loading', chunk: 1)
        expect(cursor).to be_nil

        run_sync(downloads_budget: 2)

        expect(year_states).to eq(2025 => 'loading', 2026 => 'done')
        expect(PackageMetadata::SnapshotYear.find_by(year: 2025).chunk).to eq(0)
        expect(cursor.sequence).to eq(snapshot_until)

        run_sync(downloads_budget: 2)

        expect(year_states).to eq(2025 => 'done', 2026 => 'done')
        expect(downloads).to eq(downloads.uniq)
        expect(downloads.size).to eq(6)
        expect(stored_versions.map(&:first)).to eq(%w[a0 a1 a2 b0 b1 b2])
        expect(all_calls('npm')).to eq(year_queries(2026, 2025))
      end
    end

    context 'on a first sync of three years across runs' do
      let(:start_year) { 2024 }
      let(:pds_years) do
        { 'npm' => (2024..2026).map do |year|
          year_entry(year, snapshot_until, (0..1).map { |i| shard(i, version_line("v#{year}-#{i}", '1.0.0', 1)) })
        end }
      end

      it 'asks /all once per year and resumes a year from its cached answer', :aggregate_failures do
        run_sync(downloads_budget: 3)

        expect(year_states).to eq(2024 => 'pending', 2025 => 'loading', 2026 => 'done')
        expect(all_calls('npm')).to eq(year_queries(2026, 2025))

        run_sync(downloads_budget: 3)

        expect(year_states).to eq((2024..2026).index_with('done'))
        expect(all_calls('npm')).to eq(year_queries(2026, 2025, 2024))
        expect(downloads).to eq(downloads.uniq)
        expect(stored_versions.size).to eq(6)
      end

      it 'finishes a loading older year before the newer due years', :aggregate_failures do
        create(:pm_snapshot_year, year: 2024, state: :loading, snapshot_until: snapshot_until, shard_count: 2,
          chunk: 0)

        run_sync

        expect(all_calls('npm')).to eq(year_queries(2024, 2026, 2025))
        expect(year_states).to eq((2024..2026).index_with('done'))
      end
    end

    context 'when the run crashes between two files of a shard' do
      let(:pds_years) do
        { 'npm' => [year_entry(2025, snapshot_until,
          [shard(0, files: [[version_line('a', '1.0.0', 1)], [version_line('b', '1.0.0', 1)]])])] }
      end

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
        crashed = false
        allow(PackageMetadata::DataStore::PackageVersions).to receive(:upsert).and_wrap_original do |upsert, data|
          if !crashed && data.any? { |version| version.name == 'b' }
            crashed = true
            raise ActiveRecord::QueryCanceled, 'crash between the files'
          end

          upsert.call(data)
        end
      end

      it 'rolls back the first file with the shard and loads both files next run', :aggregate_failures do
        expect { run_sync }.to raise_error(described_class::AllRegistriesFailedError)

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: nil)
        expect(stored_versions).to be_empty

        run_sync

        expect(year_states).to eq(2025 => 'done')
        expect(stored_versions).to eq([%w[a 1.0.0], %w[b 1.0.0]])
      end
    end

    context 'when the run crashes after writing a shard rows' do
      let(:pds_years) { { 'npm' => two_years.first(1) } }

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
        crashed = false
        allow(PackageMetadata::DataStore::PackageVersions).to receive(:upsert).and_wrap_original do |upsert, data|
          upsert.call(data)
          next if crashed || data.none? { |version| version.name == 'b' }

          crashed = true
          raise ActiveRecord::QueryCanceled, 'crash after the rows'
        end
      end

      it 'rolls back the shard rows with its chunk and loads the shard again next run', :aggregate_failures do
        expect { run_sync }.to raise_error(described_class::AllRegistriesFailedError)

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: 0)
        expect(stored_versions).to eq([%w[a 1.0.0]])

        run_sync

        expect(year_states).to eq(2025 => 'done')
        expect(stored_versions).to eq([%w[a 1.0.0], %w[b 1.0.0]])
      end
    end

    context 'when PDS lists a new cutoff for the loading year' do
      let(:new_until) { snapshot_until + 3_600 }
      let(:pds_years) { { 'npm' => two_years.first(1) } }

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
      end

      def year_row
        PackageMetadata::SnapshotYear.find_by(year: 2025)
      end

      def relist_year(until_value, shards)
        pds_years['npm'] = [year_entry(2025, until_value, shards)]
        Rails.cache.clear
      end

      context 'with the same shard count' do
        let(:pds_deltas) { { 'npm' => [delta(snapshot_until + 100, version_line('a', '1.0.0', 1_740_000_100))] } }

        before do
          create(:pm_checkpoint, data_type: 'package_versions', version_format: 'v3', purl_type: 'npm',
            sequence: new_until + 100, chunk: 0)
        end

        it 'continues after the loaded shards, keeps the old cutoff and replays the deltas from it',
          :aggregate_failures do
          run_sync(downloads_budget: 1)
          relist_year(new_until, [shard(0, version_line('a', '1.0.0', 1_740_000_100)), two_years.first[:shards][1]])

          run_sync

          expect(all_calls('npm')).to eq(year_queries(2025, 2025))
          expect(downloads).to eq([shard_url('npm', 2025, snapshot_until, shard(0)),
            shard_url('npm', 2025, new_until, shard(1))])
          expect(year_row).to have_attributes(state: 'replaying', snapshot_until: snapshot_until, shard_count: 2)
          expect(cursor.sequence).to eq(snapshot_until)
          expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_000)
          expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
            phase: 'year_cutoff_changed', year: 2025, from_until: snapshot_until, to_until: new_until, chunk: 0
          ))

          run_sync

          expect(stored_dates[%w[a 1.0.0]]).to eq(1_740_000_100)
          expect(cursor.sequence).to eq(snapshot_until + 100)
        end
      end

      context 'with a different shard count' do
        it 'restarts the year at the first shard with the new cutoff and count', :aggregate_failures do
          run_sync(downloads_budget: 1)
          relist_year(new_until, [*two_years.first[:shards], shard(2, version_line('e', '1.0.0', 1_740_000_000))])

          run_sync(downloads_budget: 1)

          expect(year_row).to have_attributes(state: 'loading', chunk: 0, snapshot_until: new_until, shard_count: 3)
          expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
            phase: 'year_restarted', year: 2025, from_until: snapshot_until, to_until: new_until,
            from_shard_count: 2, to_shard_count: 3
          ))

          run_sync

          expect(downloads).to eq([shard_url('npm', 2025, snapshot_until, shard(0)),
            *(0..2).map { |index| shard_url('npm', 2025, new_until, shard(index)) }])
          expect(year_row).to have_attributes(state: 'done', snapshot_until: new_until)
          expect(cursor.sequence).to eq(new_until)
        end
      end

      context 'without a stored shard count' do
        before do
          create(:pm_snapshot_year, year: 2025, state: :loading, snapshot_until: snapshot_until, chunk: 0)
        end

        it 'restarts the year at the first shard with the new cutoff and count', :aggregate_failures do
          relist_year(new_until, two_years.first[:shards])

          run_sync

          expect(downloads).to eq((0..1).map { |index| shard_url('npm', 2025, new_until, shard(index)) })
          expect(year_row).to have_attributes(state: 'done', snapshot_until: new_until, shard_count: 2)
          expect(Gitlab::AppJsonLogger).to have_received(:info).with(hash_including(
            phase: 'year_restarted', from_shard_count: nil, to_shard_count: 2
          ))
        end

        it 'continues the year when the cutoff is unchanged', :aggregate_failures do
          run_sync

          expect(downloads).not_to include(shard_url('npm', 2025, snapshot_until, shard(0)))
          expect(downloads).to include(shard_url('npm', 2025, snapshot_until, shard(1)))
          expect(year_row).to have_attributes(state: 'done', snapshot_until: snapshot_until, shard_count: nil)
        end
      end
    end

    context 'when a year is not published yet' do
      let(:pds_years) { { 'npm' => two_years.last(1) } }
      let(:pds_not_published) { { 'npm' => [2025] } }
      let(:pds_deltas) { { 'npm' => [delta(snapshot_until + 100, version_line('e', '1.0.0', 1_770_000_000))] } }

      it 'retries it after six hours, then loads it, moves the cursor back and replays the deltas',
        :aggregate_failures do
        run_sync

        expect(year_states).to eq(2025 => 'missing', 2026 => 'done')
        expect(PackageMetadata::SnapshotYear.find_by(year: 2025).next_retry_at).to eq(6.hours.from_now)

        travel 1.hour
        run_sync

        expect(all_calls('npm')).to eq(year_queries(2026, 2025))
        expect(cursor.sequence).to eq(snapshot_until + 100)

        travel 5.hours
        pds_years['npm'] = [year_entry(2025, snapshot_until + 50, two_years.first[:shards])]
        run_sync

        expect(all_calls('npm')).to eq(year_queries(2026, 2025, 2025))
        expect(year_states).to eq(2025 => 'replaying', 2026 => 'done')
        expect(cursor.sequence).to eq(snapshot_until + 50)

        run_sync

        expect(year_states[2025]).to eq('replaying')
        expect(cursor.sequence).to eq(snapshot_until + 100)

        run_sync

        expect(year_states).to eq(2025 => 'done', 2026 => 'done')
        expect(stored_versions.map(&:first)).to eq(%w[a b c d e])
      end
    end

    context 'when older years are backfilled after the deltas started' do
      let(:pds_years) { { 'npm' => two_years } }
      let(:pds_deltas) { { 'npm' => [delta(snapshot_until + 100, version_line('e', '1.0.0', 1_770_000_000))] } }

      it 'loads them newest first, moves the cursor back and replays the deltas', :aggregate_failures do
        2.times { run_sync }
        expect(cursor.sequence).to eq(snapshot_until + 100)

        backfill_until = snapshot_until + 10
        pds_years['npm'] = [
          year_entry(2023, backfill_until, [shard(0, version_line('x', '1.0.0', 1_690_000_000))]),
          year_entry(2024, backfill_until, [shard(0, version_line('y', '1.0.0', 1_720_000_000))])
        ]
        allow(described_class).to receive(:start_year).and_return(2023)
        downloads.clear

        run_sync

        expect(downloads).to eq([shard_url('npm', 2024, backfill_until, shard(0)),
          shard_url('npm', 2023, backfill_until, shard(0))])
        expect(year_states).to eq(2023 => 'replaying', 2024 => 'replaying', 2025 => 'done', 2026 => 'done')
        expect([snapshot_cached?(2023), snapshot_cached?(2024)]).to eq([false, false])
        expect(cursor.sequence).to eq(backfill_until)

        2.times { run_sync }

        expect(year_states.values).to all(eq('done'))
        expect(cursor.sequence).to eq(snapshot_until + 100)
      end
    end

    context 'when a delta brings a version from a year without a row' do
      let(:pds_years) { { 'npm' => two_years } }
      let(:pds_deltas) { { 'npm' => [delta(snapshot_until + 100, version_line('next', '1.0.0', 1_800_000_000))] } }

      it 'stores it from the delta without adding a year', :aggregate_failures do
        2.times { run_sync }

        expect(stored_versions).to include(%w[next 1.0.0])
        expect(year_states.keys).to eq([2025, 2026])
      end
    end

    context 'with seven years and one of them not published' do
      let(:start_year) { 2020 }
      let(:pds_years) do
        { 'npm' => ((2020..2026).to_a - [2022]).map { |year| year_entry(year, snapshot_until, [shard(0)]) } }
      end

      let(:pds_not_published) { { 'npm' => [2022] } }

      it 'finishes every other year and keeps the cursor at the cutoff', :aggregate_failures do
        run_sync

        expect(year_states).to eq((2020..2026).index_with { |year| year == 2022 ? 'missing' : 'done' })
        expect(cursor.sequence).to eq(snapshot_until)
      end
    end

    context 'with two registries when one fails mid-year' do
      let(:pds_years) { { 'npm' => two_years, 'pypi' => two_years } }

      before do
        stub_registries('npm', 'pypi')
        failing_url = shard_url('npm', 2025, snapshot_until, shard(1))
        allow(Gitlab::HTTP).to receive(:get).with(failing_url, anything).and_return(http_response(500, 'error'))
      end

      it 'syncs the other registry and keeps one row per year across runs', :aggregate_failures do
        2.times { run_sync }

        expect(year_states('pypi')).to eq(2025 => 'done', 2026 => 'done')
        expect(PackageMetadata::SnapshotYear.find_by(purl_type: 'npm', year: 2025))
          .to have_attributes(state: 'loading', chunk: 0)
        expect(PackageMetadata::SnapshotYear.count).to eq(4)
        expect(Gitlab::ErrorTracking).to have_received(:track_and_raise_for_dev_exception).with(
          an_instance_of(Gitlab::PackageMetadata::Connector::Pds::ResponseError), hash_including(purl_type: 'npm')
        ).twice
      end
    end

    context 'when a year cutoff does not fit the int4 cursor' do
      let(:pds_years) { { 'npm' => [year_entry(2025, 2**31, [shard(0)])] } }

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
      end

      it 'logs the failure and skips the year instead of raising', :aggregate_failures do
        expect { run_sync }.not_to raise_error

        expect(year_states).to eq(2025 => 'pending')
        expect(cursor).to be_nil
        expect(downloads).to be_empty
        expect(Gitlab::AppJsonLogger).to have_received(:error).with(hash_including(
          phase: 'cutoff_out_of_range', year: 2025, snapshot_until: 2**31
        ))
      end
    end

    context 'when a year cutoff is ahead of the cursor' do
      let(:pds_years) { { 'npm' => two_years.last(1) } }

      before do
        create(:pm_checkpoint, data_type: 'package_versions', version_format: 'v3', purl_type: 'npm',
          sequence: snapshot_until - 500, chunk: 0)
        create(:pm_snapshot_year, year: 2025, state: :done, snapshot_until: snapshot_until - 500)
      end

      it 'keeps the cursor and finishes the year' do
        run_sync

        expect([year_states[2026], cursor.sequence]).to eq(['done', snapshot_until - 500])
      end
    end

    context 'when syncing from the 2016 floor' do
      let(:pds_years) { { 'npm' => (2016..2026).map { |year| year_entry(year, snapshot_until, [shard(0)]) } } }

      before do
        allow(described_class).to receive(:start_year).and_call_original
      end

      it 'loads all eleven years within a five-shard budget per run', :aggregate_failures do
        3.times { run_sync(downloads_budget: 5) }

        expect(year_states).to eq((2016..2026).index_with('done'))
        expect(downloads.size).to eq(11)
        expect(all_calls('npm')).to eq(year_queries(*2026.downto(2016)))
      end
    end

    context 'when the admin selected a registry without a partition' do
      before do
        allow(PackageMetadata::SyncConfiguration).to receive(:configs_for).and_call_original
        stub_application_setting(package_metadata_purl_types: [Enums::Sbom.purl_types[:cargo]])
      end

      it 'adds no years and asks PDS nothing', :aggregate_failures do
        run_sync

        expect(PackageMetadata::SnapshotYear.count).to eq(0)
        expect(Gitlab::HTTP).not_to have_received(:get)
      end
    end

    context 'when PDS asks to retry later' do
      let(:pds_years) { { 'pypi' => two_years } }
      let(:pds_deltas) { { 'npm' => [delta(snapshot_until + 100, version_line('e', '1.0.0', 1))] } }
      let(:retry_later) do
        http_response(503, { reason: 'snapshot_not_yet_published' }.to_json, headers: { 'retry-after' => '300' })
      end

      let(:all_answers) { { 'npm' => -> { retry_later } } }

      before do
        stub_registries('npm', 'pypi')
        create(:pm_checkpoint, data_type: 'package_versions', version_format: 'v3', purl_type: 'npm',
          sequence: snapshot_until, chunk: 0)
      end

      it 'waits the Retry-After for that registry only and still applies its deltas', :aggregate_failures do
        run_sync

        expect(year_states('pypi')).to eq(2025 => 'done', 2026 => 'done')
        expect(year_states('npm')).to eq(2025 => 'pending', 2026 => 'pending')
        expect(cursor('npm').sequence).to eq(snapshot_until + 100)

        travel 299.seconds
        run_sync

        expect(all_calls('npm')).to eq(year_queries(2026))

        travel 2.seconds
        run_sync

        expect(all_calls('npm')).to eq(year_queries(2026, 2026))
      end
    end

    context 'when PDS answers that a year is not published' do
      let(:pds_years) { { 'npm' => two_years.first(1) } }
      let(:all_answers) do
        { 'npm' => -> { all_calls('npm').last[:start_year] == 2026 ? not_published : all_response_for_2025 } }
      end

      let(:not_published) { http_response(404, { reason: 'year_not_published' }.to_json) }
      let(:all_response_for_2025) do
        shards = (0..1).map do |index|
          { shard: format('%02x', index), signed_url: shard_url('npm', 2025, snapshot_until, shard(index)) }
        end

        http_response(200, { years: [{ year: 2025, until: snapshot_until, shards: shards }] }.to_json)
      end

      it 'marks that year missing for six hours and still loads the next year', :aggregate_failures do
        expect { run_sync }.not_to raise_error

        expect(year_states).to eq(2025 => 'done', 2026 => 'missing')
        expect(PackageMetadata::SnapshotYear.find_by(year: 2026).next_retry_at).to eq(6.hours.from_now)
        expect(all_calls('npm')).to eq(year_queries(2026, 2025))
      end
    end

    context 'when PDS answers without the asked year' do
      let(:all_answers) { { 'npm' => -> { http_response(200, { years: [], not_published: [] }.to_json) } } }

      it 'marks each year missing after asking for it alone', :aggregate_failures do
        run_sync

        expect(year_states).to eq(2025 => 'missing', 2026 => 'missing')
        expect(all_calls('npm')).to eq(year_queries(2026, 2025))
      end
    end

    context 'when PDS names non-Integer or too many years as not published' do
      let(:not_published) { ['2024', 2024.0, nil, { year: 2023 }, *(1990..2025)] }
      let(:all_answers) do
        { 'npm' => -> { http_response(200, { years: [], not_published: not_published }.to_json) } }
      end

      it 'logs only the first 20 Integer years' do
        run_sync

        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(hash_including(phase: 'years_missing', not_published: (1990..2009).to_a)).twice
      end
    end

    context 'when PDS rejects the request' do
      let(:all_answers) { { 'npm' => -> { http_response(400, 'bad purl_type') } } }

      it 'leaves the years pending, logs the rejection and asks for no other year', :aggregate_failures do
        run_sync

        expect(year_states).to eq(2025 => 'pending', 2026 => 'pending')
        expect(Gitlab::AppJsonLogger).to have_received(:error).with(hash_including(phase: 'all_rejected'))
        expect(all_calls('npm')).to eq(year_queries(2026))
      end
    end

    context 'when a listed shard has no URL' do
      let(:pds_years) do
        { 'npm' => [year_entry(2025, snapshot_until, [shard(0, version_line('a', '1.0.0', 1)), shard(1, url: nil),
          shard(2, version_line('c', '1.0.0', 1))])] }
      end

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
      end

      it 'loads up to that shard, does not finish the year and asks /all again next run', :aggregate_failures do
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: 0)
        expect(cursor).to be_nil
        expect(stored_versions).to eq([%w[a 1.0.0]])

        run_sync

        expect(all_calls('npm')).to eq(year_queries(2025, 2025))
      end
    end

    context 'when PDS lists a year incompletely while every listed shard has a URL' do
      let(:pds_years) { { 'npm' => [year_entry(2025, snapshot_until, [shard(0, version_line('a', '1.0.0', 1))])] } }
      let(:all_answers) do
        listed = { shard: '00', signed_url: shard_url('npm', 2025, snapshot_until, shard(0)) }
        unidentified = { shard: 1, signed_url: 'https://r2.example/npm/2025/unidentified.tar.zst' }
        body = { years: [{ year: 2025, until: snapshot_until, shards: [listed, unidentified] }] }

        { 'npm' => -> { http_response(200, body.to_json) } }
      end

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
        allow(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry'))
      end

      it 'loads the listed shards, leaves the year loading and asks /all again next run', :aggregate_failures do
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: 0)
        expect(cursor).to be_nil
        expect(stored_versions).to eq([%w[a 1.0.0]])
        expect(Gitlab::AppJsonLogger).to have_received(:warn).with(hash_including(phase: 'year_incomplete'))

        run_sync

        expect(all_calls('npm')).to eq(year_queries(2025, 2025))
      end
    end

    context 'when the shard listing has a gap' do
      let(:pds_years) { { 'npm' => [year_entry(2025, snapshot_until, year_2025_shards)] } }

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
        allow(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry'))
      end

      def year_2025_shards(malformed: nil)
        shards = %w[a b c d].each_with_index.map do |name, index|
          shard(index, version_line(name, '1.0.0', 1_740_000_000))
        end
        shards[malformed] = shards[malformed].merge(shard: 'zz') if malformed
        shards
      end

      it 'loads a shard PDS listed with a malformed id once PDS lists it correctly', :aggregate_failures do
        pds_years['npm'] = [year_entry(2025, snapshot_until, year_2025_shards(malformed: 2))]
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: 1)

        pds_years['npm'] = [year_entry(2025, snapshot_until, year_2025_shards)]
        run_sync

        expect(year_states).to eq(2025 => 'done')
        expect(stored_versions).to eq([%w[a 1.0.0], %w[b 1.0.0], %w[c 1.0.0], %w[d 1.0.0]])
      end

      it 'does not finish a year whose listing skips a shard index', :aggregate_failures do
        pds_years['npm'] = [year_entry(2025, snapshot_until, year_2025_shards.values_at(0, 1, 3))]
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'loading', chunk: 1)
        expect(stored_versions).to eq([%w[a 1.0.0], %w[b 1.0.0]])
        expect(Gitlab::AppJsonLogger).to have_received(:warn)
          .with(hash_including(phase: 'shard_missing', shard_index: 2))
      end

      it 'keeps the listed shard count, so a new cutoff that lists the shard correctly continues the year',
        :aggregate_failures do
        new_until = snapshot_until + 3_600
        pds_years['npm'] = [year_entry(2025, snapshot_until, year_2025_shards(malformed: 2))]
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(chunk: 1, shard_count: 4)

        pds_years['npm'] = [year_entry(2025, new_until, year_2025_shards)]
        run_sync

        expect(downloads).to eq([*(0..1).map { |index| shard_url('npm', 2025, snapshot_until, shard(index)) },
          *(2..3).map { |index| shard_url('npm', 2025, new_until, shard(index)) }])
        expect(PackageMetadata::SnapshotYear.find_by(year: 2025))
          .to have_attributes(state: 'done', snapshot_until: snapshot_until, shard_count: 4)
        expect(cursor.sequence).to eq(snapshot_until)
        expect(Gitlab::AppJsonLogger).not_to have_received(:info).with(hash_including(phase: 'year_restarted'))
      end

      it 'keeps the loaded shards on a new cutoff listed with a malformed id, also from its cached answer',
        :aggregate_failures do
        new_until = snapshot_until + 3_600
        run_sync(downloads_budget: 1)
        pds_years['npm'] = [year_entry(2025, new_until, year_2025_shards(malformed: 3))]
        Rails.cache.clear

        run_sync(downloads_budget: 1)
        run_sync

        expect(all_calls('npm')).to eq(year_queries(2025, 2025))
        expect(downloads).to eq([shard_url('npm', 2025, snapshot_until, shard(0)),
          *(1..2).map { |index| shard_url('npm', 2025, new_until, shard(index)) }])
        expect(PackageMetadata::SnapshotYear.find_by(year: 2025))
          .to have_attributes(state: 'loading', chunk: 2, snapshot_until: snapshot_until, shard_count: 4)
        expect(Gitlab::AppJsonLogger).not_to have_received(:info).with(hash_including(phase: 'year_restarted'))
      end

      it 'does not finish a loading year relisted under its cutoff with fewer shards', :aggregate_failures do
        run_sync(downloads_budget: 2)
        pds_years['npm'] = [year_entry(2025, snapshot_until, year_2025_shards.first(3))]
        Rails.cache.clear

        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025))
          .to have_attributes(state: 'loading', chunk: 1, shard_count: 4)
        expect(stored_versions).to eq([%w[a 1.0.0], %w[b 1.0.0]])
        expect(snapshot_cached?(2025)).to be(false)
        expect(Gitlab::AppJsonLogger).to have_received(:warn).with(hash_including(phase: 'year_incomplete', year: 2025))
      end
    end

    context 'when PDS lists a year without shards' do
      let(:pds_years) { { 'npm' => [] } }
      let(:all_answers) do
        body = { years: [{ year: 2025, until: snapshot_until, shards: [] }] }

        { 'npm' => -> { http_response(200, body.to_json) } }
      end

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
      end

      it 'leaves the year pending and asks /all again next run', :aggregate_failures do
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'pending', shard_count: nil)
        expect(Gitlab::AppJsonLogger).to have_received(:warn).with(hash_including(phase: 'year_incomplete'))

        run_sync

        expect(all_calls('npm')).to eq(year_queries(2025, 2025))
      end
    end

    context 'when PDS lists a year whose every shard id is malformed' do
      let(:pds_years) { { 'npm' => [year_entry(2025, snapshot_until, [shard(0).merge(shard: 'zz')])] } }

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
        allow(Gitlab::AppJsonLogger).to receive(:error)
          .with(hash_including(message: 'Skipping malformed PDS shard entry'))
      end

      it 'leaves the year pending without a shard count', :aggregate_failures do
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2025)).to have_attributes(state: 'pending', shard_count: nil)
        expect(downloads).to be_empty
        expect(Gitlab::AppJsonLogger).to have_received(:warn).with(hash_including(phase: 'year_incomplete'))
      end
    end

    context 'when the instance token is unavailable' do
      let(:pds_years) { { 'npm' => two_years } }

      before do
        allow(CloudConnector::Tokens).to receive(:get)
          .with(unit_primitive: :package_versions, resource: :instance).and_return(nil)
      end

      it 'stops before asking PDS or adding years', :aggregate_failures do
        run_sync

        expect(Gitlab::HTTP).not_to have_received(:get)
        expect(PackageMetadata::SnapshotYear.count).to eq(0)
        expect(Gitlab::AppJsonLogger).to have_received(:error).with(hash_including(phase: 'aborted_no_token'))
      end
    end

    context 'when PDS does not serve a configured registry' do
      let(:pds_years) { { 'npm' => two_years } }
      let(:supported_registries) { %w[npm] }

      before do
        stub_registries('npm', 'pypi')
      end

      it 'adds no years for it', :aggregate_failures do
        run_sync

        expect(year_states).to eq(2025 => 'done', 2026 => 'done')
        expect(year_states('pypi')).to be_empty
      end
    end

    context 'when the signed URLs of a year expire' do
      let(:pds_years) { { 'npm' => two_years } }

      before do
        expired_urls << shard_url('npm', 2026, snapshot_until, shard(1))
      end

      it 'loads the next year, then asks /all again for the expired year and finishes it', :aggregate_failures do
        run_sync

        expect(PackageMetadata::SnapshotYear.find_by(year: 2026)).to have_attributes(state: 'loading', chunk: 0)
        expect(year_states[2025]).to eq('done')
        expect(all_calls('npm')).to eq(year_queries(2026, 2025))

        run_sync

        expect(all_calls('npm')).to eq(year_queries(2026, 2025, 2026))
        expect(year_states).to eq(2025 => 'done', 2026 => 'done')
        expect(stored_versions.map(&:first)).to eq(%w[a b c d])
      end
    end

    context 'when the bulk /delta fails' do
      let(:pds_years) { { 'pypi' => two_years } }

      before do
        stub_registries('npm', 'pypi')
        create(:pm_checkpoint, data_type: 'package_versions', version_format: 'v3', purl_type: 'npm',
          sequence: snapshot_until, chunk: 0)
        allow(Gitlab::HTTP).to receive(:get).with("#{pds_base}/delta", anything).and_return(http_response(500, ''))
      end

      it 'still loads the years of the other registries, then raises', :aggregate_failures do
        expect { run_sync }.to raise_error(Gitlab::PackageMetadata::Connector::Pds::ResponseError)

        expect(year_states('pypi')).to eq(2025 => 'done', 2026 => 'done')
      end
    end

    context 'when a registry is added' do
      let(:pds_years) { { 'npm' => two_years, 'pypi' => two_years } }

      it 'adds pending years for it and loads them' do
        run_sync
        stub_registries('npm', 'pypi')
        run_sync

        expect(year_states('pypi')).to eq(2025 => 'done', 2026 => 'done')
      end
    end

    context 'with lines the fabricator rejects' do
      let(:pds_years) do
        { 'npm' => [year_entry(2025, snapshot_until, [shard(0, version_line('a', '1.0.0', 1_740_000_000),
          version_line('soon', '1.0.0', 'soon'), version_line('ms', '1.0.0', 1_740_000_000_000))])] }
      end

      let(:pds_deltas) { { 'npm' => [delta(snapshot_until + 100, version_line('late', '1.0.0', 'never'))] } }

      before do
        allow(described_class).to receive(:end_year).and_return(2025)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)
      end

      it 'counts them in the completion logs', :aggregate_failures do
        2.times { run_sync }

        expect(stored_versions).to eq([%w[a 1.0.0]])
        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(hash_including(phase: 'years_completed', purl_type: 'npm', skipped_lines: 2))
        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(hash_including(phase: 'delta_skipped_lines', purl_type: 'npm', skipped_lines: 1))
      end
    end
  end
end
