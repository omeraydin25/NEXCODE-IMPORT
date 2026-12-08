# frozen_string_literal: true

module Workforce
  module Sync
    # Writes the workforce units of a sync run in bounded batches, with no transaction around them, like
    # PeopleWriter. Units are written root to leaf and removed leaf to root, so the parent links form a
    # tree after every statement. Ancestry paths can be stale between statements, and are correct when
    # the upsert step ends.
    class UnitWriter
      include Gitlab::Utils::StrongMemoize

      BATCH_SIZE = Workforce::SyncWritable::SYNC_BATCH_SIZE

      # @param hierarchy [Workforce::Hierarchy]
      # @param unit_type [String]
      # @param units [Array<Workforce::Sync::UnitNormalizer::Unit>] ordered root to leaf
      def initialize(hierarchy, unit_type, units)
        @hierarchy = hierarchy
        @unit_type = unit_type
        @units = units
        @paths = {}
      end

      # @note One level at a time, because a child's path needs its parent's id, which a new parent only
      #   has once it is inserted.
      # @return [Hash{Symbol => Integer}] units_joined and units_changed
      def upsert
        counts = { units_joined: 0, units_changed: 0 }

        units.chunk_while { |unit, other| unit.depth == other.depth }.each do |level|
          level.each_slice(BATCH_SIZE) { |batch| upsert_batch(batch, counts) }
        end

        counts
      end

      # @return [Hash{Symbol => Integer}] units_left
      def remove
        leaver_ids.each_slice(BATCH_SIZE) { |ids| Workforce::Unit.delete_ids(hierarchy, ids) }

        { units_left: leaver_ids.size }
      end

      # @return [Hash{String => Integer}] `external_xid => id` of every stored unit, leavers included, once upsert ran
      def unit_ids
        current.transform_values { |stored| stored[:id] }
      end
      strong_memoize_attr :unit_ids

      private

      attr_reader :hierarchy, :unit_type, :units, :paths

      # @note Read once, before the first write, so both steps work from the same state.
      def current
        Workforce::Unit.sync_state(hierarchy, unit_type)
      end
      strong_memoize_attr :current

      def upsert_batch(batch, counts)
        rows = batch.filter_map { |unit| changed_row(unit) }
        return if rows.empty?

        written = Workforce::Unit.upsert_changed(hierarchy, unit_type, rows)
        new_ids = written.reject { |xid, _| current.key?(xid) }

        Workforce::Unit.append_own_ids(hierarchy, new_ids.values) if new_ids.any?
        new_ids.each do |xid, id|
          unit_ids[xid] = id
          paths[xid] += [id]
        end

        counts[:units_joined] += new_ids.size
        counts[:units_changed] += written.size - new_ids.size
      end

      def changed_row(unit)
        stored = current[unit.external_xid]
        parent_path = unit.parent_xid ? paths.fetch(unit.parent_xid) : []
        # A new unit gets its own id once inserted.
        paths[unit.external_xid] = stored ? parent_path + [stored[:id]] : parent_path

        row = {
          name: unit.name,
          parent_external_xid: unit.parent_xid,
          manager_external_xid: unit.manager_xid,
          traversal_ids: paths[unit.external_xid]
        }
        return if stored && stored.except(:id) == row

        row.merge(external_xid: unit.external_xid)
      end

      # @note Deepest first, so no removed unit is left pointing at a removed parent between statements, which
      #   keeps the parent links a valid tree after every batch.
      def leaver_ids
        desired = units.to_set(&:external_xid)

        current.reject { |xid, _| desired.include?(xid) }.values
          .sort_by { |stored| -stored[:traversal_ids].size }
          .map { |stored| stored.fetch(:id) }
      end
      strong_memoize_attr :leaver_ids
    end
  end
end
