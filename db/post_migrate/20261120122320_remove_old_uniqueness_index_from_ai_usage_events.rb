# frozen_string_literal: true

class RemoveOldUniquenessIndexFromAiUsageEvents < Gitlab::Database::Migration[2.4]
  include Gitlab::Database::PartitioningMigrationHelpers

  disable_ddl_transaction!
  milestone '19.7'

  TABLE_NAME = :ai_usage_events
  INDEX_NAME = 'idx_ai_usage_events_uniqueness'

  def up
    remove_concurrent_partitioned_index_by_name(TABLE_NAME, INDEX_NAME)
  end

  # @note Fails once the same tuple exists in two organizations; remove those duplicates before rolling back.
  def down
    add_concurrent_partitioned_index(
      TABLE_NAME,
      %w[namespace_id user_id event timestamp],
      name: INDEX_NAME,
      unique: true,
      nulls_not_distinct: true
    )
  end
end
