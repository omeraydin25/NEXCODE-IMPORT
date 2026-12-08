# frozen_string_literal: true

class AddShardCountToPmSnapshotYears < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE_NAME = :pm_snapshot_years
  CONSTRAINT_NAME = 'check_pm_snapshot_years_shard_count'

  def up
    with_lock_retries do
      add_column TABLE_NAME, :shard_count, :integer, limit: 2, if_not_exists: true
    end

    add_check_constraint TABLE_NAME, 'shard_count > 0', CONSTRAINT_NAME
  end

  # @note Reversibility tested on the main, ci and sec test databases: down then up leaves db/structure.sql unchanged.
  def down
    remove_check_constraint TABLE_NAME, CONSTRAINT_NAME

    with_lock_retries do
      remove_column TABLE_NAME, :shard_count, if_exists: true
    end
  end
end
