# frozen_string_literal: true

class AddUserIdIdIndexToProtectedBranchAccessLevels < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  MERGE_INDEX_NAME = 'index_pb_merge_access_levels_on_user_id_and_id'
  PUSH_INDEX_NAME = 'index_pb_push_access_levels_on_user_id_and_id'

  def up
    add_concurrent_index :protected_branch_merge_access_levels, [:user_id, :id],
      where: 'user_id IS NOT NULL', name: MERGE_INDEX_NAME
    add_concurrent_index :protected_branch_push_access_levels, [:user_id, :id],
      where: 'user_id IS NOT NULL', name: PUSH_INDEX_NAME
  end

  def down
    # Tested by running db:migrate:down and db:migrate:up locally on the main, ci and sec databases.
    remove_concurrent_index_by_name :protected_branch_merge_access_levels, MERGE_INDEX_NAME
    remove_concurrent_index_by_name :protected_branch_push_access_levels, PUSH_INDEX_NAME
  end
end
