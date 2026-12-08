# frozen_string_literal: true

module Geo
  # Marks object storage registries on a reattached Geo secondary as synced and verified in bulk, for one shard of
  # the bucket. It checks the site first, plans the shard's listing units, lists each unit once and lets a
  # Gitlab::Geo::BulkRegistryMark::Marker per data type compare and mark the rows.
  #
  # Read only unless `write` is true. Rows the normal sync takes meanwhile are left alone, so a rerun carries on.
  class BulkRegistryMarkService
    BATCH_SIZE = 1_000

    # @return [Hash] the result so far, also when #execute raised
    attr_reader :result

    # @param [String] geo_node_name the name of the Geo site this must run on
    # @param [Array<String>] data_types keys of Gitlab::Geo::BulkRegistryMark::DATA_TYPES
    # @param [Time] cutoff only records created before this time are marked
    # @param [Integer] shard_index this run's shard, from 0
    # @param [Integer] shard_count number of shards
    # @param [Boolean] write update the matched rows; read only when false
    # @param [Boolean] match_all_rows read only: evaluate every row, not only brand new ones
    def initialize(
      geo_node_name:, data_types:, cutoff:, shard_index:, shard_count:, write: false, match_all_rows: false
    )
      @geo_node_name = geo_node_name
      @data_types = data_types
      @cutoff = cutoff
      @shard_index = shard_index
      @shard_count = shard_count
      @write = write
      @match_all_rows = match_all_rows
      @listers = {}
      @result = { shard_index: shard_index, shard_count: shard_count, write: write, match_all_rows: match_all_rows,
                  units: 0 }
    end

    # @return [Hash] the result
    # @raise [Gitlab::Geo::BulkRegistryMark::Preflight::Error] when this site must not be marked
    def execute
      started = Gitlab::Metrics::System.monotonic_time
      result[:started_at] = Time.current.utc.iso8601(6)

      Gitlab::Geo::BulkRegistryMark::Preflight.new(geo_node_name: geo_node_name, data_types: data_types).check!

      planner.each_unit { |unit| process_unit(unit) }

      result
    ensure
      finish_result(started)
    end

    private

    attr_reader :geo_node_name, :data_types, :cutoff, :shard_index, :shard_count, :write, :match_all_rows, :listers

    def planner
      Gitlab::Geo::BulkRegistryMark::Planner.new(data_types: data_types, shard_index: shard_index,
        shard_count: shard_count)
    end

    def markers
      @markers ||= data_types.index_with do |data_type|
        Gitlab::Geo::BulkRegistryMark::Marker.new(data_type: data_type, cutoff: cutoff, write: write,
          match_all_rows: match_all_rows)
      end
    end

    def process_unit(unit)
      model_ids = unit.model_ids.select { |data_type, ids| markers.key?(data_type) && ids.any? }
      result[:units] += 1
      return if model_ids.empty?

      listing = lister_for(unit.bucket, model_ids.each_key.first).list(unit.prefix,
        skip_prefixes: unit.skip_prefixes || [], start_after: unit.start_after, stop_before: unit.stop_before)

      model_ids.each do |data_type, ids|
        ids.each_slice(BATCH_SIZE) { |batch| markers[data_type].mark(batch, listing) }
      end
    end

    def lister_for(bucket, data_type)
      listers[bucket] ||= begin
        uploader = Gitlab::Geo::BulkRegistryMark::DATA_TYPES.fetch(data_type)[:uploader].constantize
        Gitlab::Geo::BulkRegistryMark::BucketLister.new(
          storage: Fog::Storage.new(uploader.object_store_credentials), bucket: bucket)
      end
    end

    def finish_result(started)
      result[:finished_at] = Time.current.utc.iso8601(6)
      result[:elapsed_s] = (Gitlab::Metrics::System.monotonic_time - started).round(1)
      result[:counts] = (@markers || {}).transform_values do |marker|
        marker.counters.merge(net_updated: marker.counters[:updated] - marker.counters[:reset_after_recheck])
      end
      result[:list_requests] = listers.values.sum(&:request_count)
      result[:list_request_seconds] = listers.values.sum(&:request_seconds).round(2)
    end
  end
end
