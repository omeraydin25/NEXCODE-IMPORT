# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  class PackageVersionSyncService < V3SyncService
    MAX_LEASE_LENGTH = 22.minutes
    START_YEAR = 2016
    MISSING_RETRY_DELAY = 6.hours
    SNAPSHOT_YEARS_CACHE_TTL = 5.hours
    MAX_CURSOR = (2**31) - 1

    class << self
      # @return [String]
      def data_type
        'package_versions'
      end

      # @return [Class]
      def fabricator_class
        DataObjectFabricator
      end

      # @return [ActiveSupport::Duration]
      def max_lease_length
        MAX_LEASE_LENGTH
      end

      # @return [ActiveSupport::Duration]
      def max_sync_duration
        20.minutes
      end

      # @return [Integer]
      def ingest_slice_size
        DataStore::PackageVersions::MAX_ROWS_PER_STATEMENT
      end

      # @return [ActiveSupport::Duration]
      def throttle_rate
        0.1.seconds
      end

      # @return [String]
      def log_event
        'package_version_sync'
      end

      # @note https://gitlab.com/gitlab-org/gitlab/-/work_items/643636 replaces this with an admin setting.
      # @return [Integer] the first calendar year a registry syncs
      def start_year
        START_YEAR
      end

      # @return [Integer] the last calendar year a registry syncs
      def end_year
        Time.current.utc.year
      end

      # @note Deltas run first, then year shards in the time left. A registry with a cursor gets deltas,
      #   and a registry with a due year gets its year step, so one registry can do both in a run.
      #   The year step runs even when the bulk /delta raises; that error is raised afterwards.
      # @param lease [Gitlab::ExclusiveLease] the lease the worker holds for the run
      # @return [void]
      # @raise [AllRegistriesFailedError] when every registry the run reached failed
      def execute(lease:)
        batch_id = SecureRandom.uuid
        signal = PackageMetadata::DatabaseHealthStopSignal.new(lease, max_lease_length, max_sync_duration,
          tables: %w[pm_published_versions pm_snapshot_years])

        configs = SyncConfiguration.configs_for(data_type)
        validate_v3_configs!(configs)

        checkpoints = PackageMetadata::Checkpoint
          .for_dataset(data_type, SyncConfiguration::VERSION_FORMAT_V3)
          .index_by(&:purl_type)
        syncs = configs.map do |config|
          { config: config, checkpoint: checkpoints[config.purl_type] || new_checkpoint(config) }
        end

        return if pds_backed?(syncs) && !pds_token_available?(batch_id)

        syncs = filter_to_supported(syncs, batch_id)
        DataStore::SnapshotYears.ensure_pending(data_type: data_type,
          purl_types: syncs.map { |sync| sync[:config].purl_type }, years: start_year..end_year)

        delta_syncs = syncs.select { |sync| bulk_delta?(sync[:config], sync[:checkpoint]) }

        begin
          sync_bulk_delta(delta_syncs, signal, batch_id)
          finish_replays(delta_syncs)
        ensure
          sync_individually(syncs.select { |sync| years_due?(sync[:config]) }, signal, batch_id)
        end

        raise_if_every_registry_failed(syncs)
      end

      private

      # @param config [SyncConfiguration]
      # @param checkpoint [Checkpoint]
      # @return [Boolean] whether the registry has a cursor to apply deltas from
      def bulk_delta?(config, checkpoint)
        config.storage_type == :pds && checkpoint.persisted? && checkpoint.sequence.to_i > 0
      end

      # @param config [SyncConfiguration]
      # @return [Boolean] whether the registry has a year to load
      def years_due?(config)
        SnapshotYear.for_registry(data_type, config.purl_type).due.exists?
      end

      # @note Keeps each registry's /delta entry count on its sync, so finish_replays can tell a registry
      #   PDS has nothing more for from one it did not answer for.
      # @param syncs [Array<Hash>] the registries in the bulk /delta
      # @param counts [Hash{String => Integer}] the delta archives PDS offered per purl type
      # @return [void]
      def track_delta_backlog(syncs, counts)
        syncs.each { |sync| sync[:delta_entry_count] = counts[sync[:config].purl_type] }
        super
      end

      # @param syncs [Array<Hash>] the registries that ran deltas
      # @return [void]
      def finish_replays(syncs)
        syncs.each do |sync|
          next unless sync[:succeeded] && sync[:delta_entry_count] == 0

          DataStore::SnapshotYears.finish_replays(data_type: data_type, purl_type: sync[:config].purl_type)
        end
      end
    end

    # @note The year step for one registry: asks /all for one due year at a time, loads its shards one
    #   per transaction, and finishes each year whose shards are all in.
    # @return [void]
    def execute
      @started_at = Gitlab::Metrics::System.monotonic_time
      return log_year_event('retry_wait', 'PDS asked to retry later; year step skipped') if retry_wait?

      load_order(SnapshotYear.for_registry(self.class.data_type, sync_config.purl_type).due.to_a).each do |row|
        break if signal.stop? || @years_halted

        load_due_year(row)
      end

      log_year_event('years_completed', 'year step completed')
    end

    # @param files [Enumerable<BaseDataFile>] the registry's delta files
    # @return [void]
    def ingest_prefetched(files)
      super
      self.class.log(:info, "#{self.class.dataset_label} deltas ingested", event: self.class.log_event,
        phase: 'delta_skipped_lines', batch_id: batch_id, purl_type: sync_config.purl_type,
        skipped_lines: skipped_lines)
    end

    private

    # @note Newest year first, so the lookup trusts the current year early: rule 1 of
    #   https://gitlab.com/gitlab-org/gitlab/-/work_items/641643#note_4359061843, signed off in note_4377840469.
    # @param rows [Array<SnapshotYear>]
    # @return [Array<SnapshotYear>] the loading years first, then the rest newest first
    def load_order(rows)
      rows.sort_by { |row| [row.loading? ? 0 : 1, -row.year] }
    end

    # @note Rule 2 of https://gitlab.com/gitlab-org/gitlab/-/work_items/641643#note_4359061843, as confirmed in
    #   note_4384615958: the same listed shard count keeps the loaded shards and the earlier cutoff, so the
    #   deltas replay from it once the year finishes. A new or unknown listed shard count restarts the year.
    # @param row [SnapshotYear] a loading year
    # @param snapshot [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot] with a new cutoff
    # @return [void]
    def change_cutoff(row, snapshot)
      return restart_year(row, snapshot) unless row.shard_count == snapshot.listed_shard_count

      log_year_event('year_cutoff_changed', 'year cutoff changed; continuing with the loaded shards',
        year: row.year, from_until: row.snapshot_until, to_until: snapshot.snapshot_until, chunk: row.chunk)
    end

    # @param row [SnapshotYear] a loading year
    # @param snapshot [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot] with a new cutoff
    # @return [void]
    def restart_year(row, snapshot)
      log_year_event('year_restarted', 'year cutoff changed; restarting at the first shard', year: row.year,
        from_until: row.snapshot_until, to_until: snapshot.snapshot_until,
        from_shard_count: row.shard_count, to_shard_count: snapshot.listed_shard_count)
      start_loading(row, snapshot)
    end

    # @param row [SnapshotYear] a due year
    # @param snapshot [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot]
    # @return [void]
    def start_loading(row, snapshot)
      DataStore::SnapshotYears.start(row, snapshot_until: snapshot.snapshot_until,
        shard_count: snapshot.listed_shard_count)
    end

    # @note A year whose signed URLs expire stays loading, and the next run asks /all for it again.
    # @param row [SnapshotYear] a due year
    # @return [void]
    def load_due_year(row)
      snapshot = snapshot_for(row)
      load_year(row, snapshot) if snapshot
    rescue Gitlab::PackageMetadata::Connector::PackageVersionsPds::ExpiredUrlError
      clear_cached_snapshot(row.year)
      log_year_event('urls_expired', 'signed URLs expired; asking /all again next run', year: row.year)
    end

    # @note PDS changes a year's shard count only with a new cutoff (note_4384615958 of
    #   https://gitlab.com/gitlab-org/gitlab/-/work_items/641643), so a loading year relisted under its
    #   cutoff with another count is left loading.
    # @param row [SnapshotYear]
    # @param snapshot [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot]
    # @return [void]
    def load_year(row, snapshot)
      if snapshot.snapshot_until > MAX_CURSOR
        return log_year_event('cutoff_out_of_range', 'year cutoff does not fit the cursor; year skipped',
          severity: :error, year: row.year, snapshot_until: snapshot.snapshot_until)
      end

      return year_incomplete(row) if snapshot.shards.empty?

      if row.loading?
        if row.snapshot_until != snapshot.snapshot_until
          change_cutoff(row, snapshot)
        elsif row.shard_count && row.shard_count != snapshot.listed_shard_count
          return year_incomplete(row)
        end
      else
        start_loading(row, snapshot)
      end

      return unless load_shards(row, snapshot)
      return year_incomplete(row) unless snapshot.complete?

      state = DataStore::SnapshotYears.finish(row, **cursor_attributes)
      clear_cached_snapshot(row.year)
      @years_finished = years_finished + 1
      log_year_event('year_finished', 'year finished', year: row.year, state: state,
        snapshot_until: row.snapshot_until)
    end

    # @note The next run asks /all for the year again.
    # @param row [SnapshotYear] a due year whose listing can't be loaded as it stands
    # @return [void]
    def year_incomplete(row)
      clear_cached_snapshot(row.year)
      log_year_event('year_incomplete', 'year listing cannot be loaded as it stands; year not finished',
        severity: :warn, year: row.year)
    end

    # @note Each shard commits its rows and its chunk in one transaction, and the first shard
    #   missing from the listing or without a URL stops the year, so `chunk` never moves past a
    #   shard that wasn't loaded.
    # @param row [SnapshotYear] a loading year
    # @param snapshot [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot]
    # @return [Boolean] whether every listed shard is loaded
    def load_shards(row, snapshot)
      next_index = row.chunk ? row.chunk + 1 : 0

      snapshot.shards.each do |shard|
        next if shard.index < next_index

        unless shard.index == next_index
          clear_cached_snapshot(row.year)
          log_year_event('shard_missing', 'PDS listing skips a shard; year left loading', severity: :warn,
            year: row.year, shard_index: next_index)
          return false
        end

        unless shard.url
          clear_cached_snapshot(row.year)
          log_year_event('shard_without_url', 'PDS listed a shard without a URL; year left loading',
            severity: :warn, year: row.year, shard_index: shard.index)
          return false
        end

        return false if signal.stop?

        files = connector.shard_files(shard, snapshot_until: snapshot.snapshot_until)
        load_shard(row, shard.index, files)
        next_index += 1
        @shards_loaded = shards_loaded + 1
        throttle
      end

      true
    end

    # @param row [SnapshotYear] a loading year
    # @param chunk [Integer] the shard index
    # @param files [Array<Gitlab::PackageMetadata::Connector::BaseDataFile>] the shard's data files
    # @return [void]
    def load_shard(row, chunk, files)
      @loading_shard = true
      DataStore::SnapshotYears.load_chunk(row, chunk) { files.each { |file| ingest_file(file) } }
    ensure
      @loading_shard = false
    end

    # @note A shard's slices share one open transaction, so the pause waits until the shard commits.
    # @return [void]
    def throttle
      super unless @loading_shard
    end

    # @note A `retry_later` or rejected answer halts the year step for this run.
    # @param row [SnapshotYear] a due year
    # @return [YearSnapshot, nil] the year's snapshot, or nil when PDS has none to load now
    def snapshot_for(row)
      cached = cached_snapshot(row.year)
      return cached if cached

      response = connector.snapshot_years(start_year: row.year, end_year: row.year)

      case response.status
      when :ok
        listed_snapshot(row, response)
      when :retry_later
        Rails.cache.write(retry_wait_key, true, expires_in: response.retry_after.seconds)
        @years_halted = true
        nil
      when :year_not_published
        mark_missing(row, not_published: [row.year])
      else
        log_year_event('all_rejected', 'PDS rejected the /all request; year step skipped', severity: :error,
          year: row.year)
        @years_halted = true
        nil
      end
    end

    # @param row [SnapshotYear] the asked year
    # @param response [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearsResponse] an :ok answer
    # @return [YearSnapshot, nil] the year's snapshot, or nil when PDS didn't list it
    def listed_snapshot(row, response)
      snapshot = response.years.find { |year_snapshot| year_snapshot.year == row.year }
      return mark_missing(row, not_published: response.not_published) unless snapshot

      Rails.cache.write(snapshot_cache_key(row.year), serialize(snapshot), expires_in: SNAPSHOT_YEARS_CACHE_TTL)
      snapshot
    end

    # @note A year PDS neither lists nor names as not published is treated as not published.
    # @param row [SnapshotYear] the year PDS has no snapshot for
    # @param not_published [Array] the years PDS named as not published, as PDS sent them
    # @return [nil]
    def mark_missing(row, not_published:)
      DataStore::SnapshotYears.mark_missing([row], retry_at: MISSING_RETRY_DELAY.from_now)
      log_year_event('years_missing', 'year not published; retrying later', year: row.year,
        not_published: not_published.grep(Integer).first(20))
      nil
    end

    # @param year [Integer]
    # @return [YearSnapshot, nil]
    def cached_snapshot(year)
      entry = Rails.cache.read(snapshot_cache_key(year))
      deserialize(entry) if entry
    end

    # @param year [Integer]
    # @return [void]
    def clear_cached_snapshot(year)
      Rails.cache.delete(snapshot_cache_key(year))
    end

    # @param snapshot [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot]
    # @return [Array] the year, cutoff, completeness, shard indexes with URLs and listed shard count
    def serialize(snapshot)
      shards = snapshot.shards.map { |shard| [shard.index, shard.url] }
      [snapshot.year, snapshot.snapshot_until, snapshot.complete?, shards, snapshot.listed_shard_count]
    end

    # @param entry [Array] a #serialize result
    # @return [Gitlab::PackageMetadata::Connector::PackageVersionsPds::YearSnapshot]
    def deserialize(entry)
      year, snapshot_until, complete, shards, listed_shard_count = entry
      pds = Gitlab::PackageMetadata::Connector::PackageVersionsPds

      pds::YearSnapshot.new(year: year, snapshot_until: snapshot_until, complete: complete,
        listed_shard_count: listed_shard_count,
        shards: shards.map { |index, url| pds::Shard.new(index: index, url: url) })
    end

    # @return [Boolean] whether PDS asked this registry to wait before the next /all
    def retry_wait?
      Rails.cache.exist?(retry_wait_key)
    end

    # @param year [Integer]
    # @return [Array] a key per endpoint, registry and year
    def snapshot_cache_key(year)
      ['package_metadata', self.class.data_type, 'snapshot_year', sync_config.base_uri, sync_config.purl_type, year]
    end

    # @return [Array] a key per endpoint and registry
    def retry_wait_key
      ['package_metadata', self.class.data_type, 'retry_after', sync_config.base_uri, sync_config.purl_type]
    end

    # @return [Hash] the data type, version format and purl type of the registry cursor
    def cursor_attributes
      { data_type: sync_config.data_type, version_format: sync_config.version_format,
        purl_type: sync_config.purl_type }
    end

    # @note Counts the records the fabricator turns away, which it reports one by one and never totals.
    # @param file [Gitlab::PackageMetadata::Connector::BaseDataFile]
    # @return [Boolean] whether the file's rows are persisted
    def ingest_file(file)
      records = 0
      ingested_before = versions_ingested
      counted = file.lazy.map do |record|
        records += 1
        record
      end

      super(counted).tap { @skipped_lines = skipped_lines + records - (versions_ingested - ingested_before) }
    end

    # @note DataStore::PackageVersions.upsert raises on a database failure and skips invalid rows on
    #   purpose, so the slice always counts as persisted.
    # @param data [Array<DataObjects::PackageVersion>] one slice of a data file
    # @return [true]
    def ingest(data, _file)
      DataStore::PackageVersions.upsert(data)
      @versions_ingested = versions_ingested + data.size
      true
    end

    # @param phase [String] the log phase
    # @param message [String]
    # @param severity [Symbol]
    # @param fields [Hash] extra log fields
    # @return [void]
    def log_year_event(phase, message, severity: :info, **fields)
      self.class.log(severity, "#{self.class.dataset_label} sync: #{message}", event: self.class.log_event,
        phase: phase, batch_id: batch_id, purl_type: sync_config.purl_type, shards_loaded: shards_loaded,
        years_finished: years_finished, skipped_lines: skipped_lines,
        duration_s: (Gitlab::Metrics::System.monotonic_time - started_at).round(2), **fields)
    end

    # @return [Integer] shards loaded this run
    def shards_loaded
      @shards_loaded || 0
    end

    # @return [Integer] years finished this run
    def years_finished
      @years_finished || 0
    end

    # @return [Integer] records the fabricator turned away this run
    def skipped_lines
      @skipped_lines || 0
    end

    # @return [Integer] versions handed to the data store this run
    def versions_ingested
      @versions_ingested || 0
    end
  end
end
