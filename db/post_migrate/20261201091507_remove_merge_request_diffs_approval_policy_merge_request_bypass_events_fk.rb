# frozen_string_literal: true

class RemoveMergeRequestDiffsApprovalPolicyMergeRequestBypassEventsFk < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  FOREIGN_KEY_NAME = "fk_3af6fb67aa"

  def up
    with_lock_retries do
      remove_foreign_key_if_exists(:approval_policy_merge_request_bypass_events, :merge_request_diffs,
        name: FOREIGN_KEY_NAME, reverse_lock_order: true)
    end
  end

  def down
    add_concurrent_foreign_key(:approval_policy_merge_request_bypass_events, :merge_request_diffs,
      name: FOREIGN_KEY_NAME, column: :merge_request_diff_id,
      target_column: :id, on_delete: :nullify)
  end
end
