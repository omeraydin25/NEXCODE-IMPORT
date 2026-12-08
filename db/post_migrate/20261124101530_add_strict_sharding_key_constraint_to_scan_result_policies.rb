# frozen_string_literal: true

class AddStrictShardingKeyConstraintToScanResultPolicies < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE_NAME = :scan_result_policies
  COLUMNS = %i[namespace_id project_id].freeze
  # The auto-generated name for these columns is `check_2c600018b6`, which is
  # the existing `>= 1` constraint. Use an explicit name so the helper does not skip it.
  CONSTRAINT_NAME = 'check_scan_result_policies_sharding_key_eq_one'

  def up
    add_multi_column_not_null_constraint(TABLE_NAME, *COLUMNS, constraint_name: CONSTRAINT_NAME, validate: false)
  end

  def down
    remove_multi_column_not_null_constraint(TABLE_NAME, *COLUMNS, constraint_name: CONSTRAINT_NAME)
  end
end
