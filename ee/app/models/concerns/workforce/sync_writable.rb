# frozen_string_literal: true

module Workforce
  # The batched writes of a sync run, shared by the people, workforce units and memberships of a hierarchy.
  # Each takes one batch and is one statement, so no transaction grows with the size of the workforce.
  # An includer has an `in_hierarchy` scope and the tenant columns of Workforce::Person; pluck_in_sync_batches
  # also needs an external_xid column.
  module SyncWritable
    extend ActiveSupport::Concern

    SYNC_BATCH_SIZE = 1_000

    class_methods do
      # @note Batches by external_xid, so every batch uses the includer's unique index ending in
      #   external_xid and skips other tenants' rows.
      # @param scope [ActiveRecord::Relation] the rows of one hierarchy
      # @param columns [Array<Symbol>]
      # @return [Array<Array>]
      def pluck_in_sync_batches(scope, *columns)
        rows = []

        scope.each_batch(of: SYNC_BATCH_SIZE, column: :external_xid) do |batch|
          rows.concat(batch.limit(SYNC_BATCH_SIZE).pluck(*columns))
        end

        rows
      end

      # @note Writes only rows that the conflict filter of on_duplicate lets through, so unchanged rows send no
      #   replication event. upsert_all skips populate_sharding_key, so the tenant columns are set here.
      # @param hierarchy [Workforce::Hierarchy]
      # @param rows [Array<Hash>] at most SYNC_BATCH_SIZE
      # @param unique_by [Symbol] the conflict index
      # @param on_duplicate [String] the SET and WHERE clauses of the conflict update
      # @param returning [Array<String>, false]
      # @param attributes [Hash] columns with the same value in every row
      # @return [ActiveRecord::Result]
      def upsert_sync_rows(hierarchy, rows, unique_by:, on_duplicate:, returning: false, **attributes)
        now = Time.current
        tenant = {
          workforce_hierarchy_id: hierarchy.id, group_id: hierarchy.group_id,
          organization_id: hierarchy.organization_id, created_at: now, updated_at: now, **attributes
        }

        upsert_all(
          rows.map { |row| row.merge(tenant) },
          unique_by: unique_by,
          on_duplicate: Arel.sql(on_duplicate),
          record_timestamps: false,
          returning: returning
        )
      end

      # @param hierarchy [Workforce::Hierarchy]
      # @param ids [Array<Integer>] at most SYNC_BATCH_SIZE
      # @return [void]
      def delete_ids(hierarchy, ids)
        in_hierarchy(hierarchy).id_in(ids).delete_all

        nil
      end
    end
  end
end
