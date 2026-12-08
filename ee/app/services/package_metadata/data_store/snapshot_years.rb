# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module DataStore
    class SnapshotYears
      extend Transaction

      # @param data_type [String]
      # @param purl_types [Array<String>] the configured registries
      # @param years [Range<Integer>] the calendar years every registry must have a row for
      # @return [void]
      def self.ensure_pending(data_type:, purl_types:, years:)
        rows = purl_types.product(years.to_a).map do |purl_type, year|
          { purl_type: purl_type, data_type: data_type, year: year, state: :pending }
        end
        return if rows.empty?

        ::PackageMetadata::SnapshotYear.insert_all(rows, unique_by: %i[purl_type data_type year], returning: false)
        nil
      end

      # @param year_row [PackageMetadata::SnapshotYear]
      # @param snapshot_until [Integer] the export cutoff PDS listed for the year
      # @param shard_count [Integer] the number of shards PDS listed for the year
      # @return [void]
      def self.start(year_row, snapshot_until:, shard_count:)
        year_row.update!(state: :loading, snapshot_until: snapshot_until, shard_count: shard_count, chunk: nil,
          next_retry_at: nil)
      end

      # @param year_row [PackageMetadata::SnapshotYear]
      # @param chunk [Integer] the shard the block loads
      # @yield the writes of the shard's rows
      # @return [void]
      def self.load_chunk(year_row, chunk)
        pm_transaction do
          yield
          year_row.update!(chunk: chunk)
        end
      end

      # @note The cursor becomes the earlier of itself and the year's cutoff. A cursor that moved back
      #   replays the deltas after the cutoff, so the year stays `replaying` until they are applied.
      #   A year that finishes while another year of the registry is replaying waits for the same replay.
      # @param year_row [PackageMetadata::SnapshotYear] a loaded year
      # @param data_type [String] the data type of the registry cursor
      # @param version_format [String]
      # @param purl_type [String]
      # @return [String] the year's new state, `done` or `replaying`
      def self.finish(year_row, data_type:, version_format:, purl_type:)
        snapshot_until = year_row.snapshot_until

        pm_transaction do
          cursor = ::PackageMetadata::Checkpoint.with_path_components(data_type, version_format, purl_type)
          cursor.lock! if cursor.persisted?
          existing = cursor.sequence.to_i > 0
          moved_back = existing && cursor.sequence > snapshot_until

          replaying = moved_back ||
            ::PackageMetadata::SnapshotYear.for_registry(year_row.data_type, year_row.purl_type).replaying.exists?

          cursor.update!(sequence: snapshot_until, chunk: 0, full_sync_target_sequence: nil) if !existing || moved_back
          year_row.update!(state: replaying ? :replaying : :done, completed_at: Time.current)
        end

        year_row.state
      end

      # @param year_rows [Array<PackageMetadata::SnapshotYear>]
      # @param retry_at [Time] when the years are due again
      # @return [void]
      def self.mark_missing(year_rows, retry_at:)
        ::PackageMetadata::SnapshotYear.id_in(year_rows.map(&:id)).update_all(
          state: :missing, next_retry_at: retry_at, chunk: nil, snapshot_until: nil, shard_count: nil,
          updated_at: Time.current
        )
        nil
      end

      # @param data_type [String]
      # @param purl_type [String]
      # @return [void]
      def self.finish_replays(data_type:, purl_type:)
        ::PackageMetadata::SnapshotYear.for_registry(data_type, purl_type).replaying
          .update_all(state: :done, updated_at: Time.current)
        nil
      end
    end
  end
end
