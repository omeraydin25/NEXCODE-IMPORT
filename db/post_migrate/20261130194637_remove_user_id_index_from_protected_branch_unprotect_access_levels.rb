# frozen_string_literal: true

class RemoveUserIdIndexFromProtectedBranchUnprotectAccessLevels < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  INDEX_NAME = 'index_protected_branch_unprotect_access_levels_on_user_id'

  def up
    remove_concurrent_index_by_name :protected_branch_unprotect_access_levels, INDEX_NAME
  end

  def down
    # Tested by running db:migrate:down and db:migrate:up locally on the main and ci databases.
    add_concurrent_index :protected_branch_unprotect_access_levels, :user_id, name: INDEX_NAME
  end
end
