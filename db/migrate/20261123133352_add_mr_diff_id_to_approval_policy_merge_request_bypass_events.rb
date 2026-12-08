# frozen_string_literal: true

class AddMrDiffIdToApprovalPolicyMergeRequestBypassEvents < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  INDEX_NAME = 'index_approval_policy_mr_bypass_events_on_mr_diff_id'

  def up
    with_lock_retries do
      add_column :approval_policy_merge_request_bypass_events, :merge_request_diff_id, :bigint, if_not_exists: true
    end

    add_concurrent_index :approval_policy_merge_request_bypass_events, :merge_request_diff_id, name: INDEX_NAME
    add_concurrent_foreign_key :approval_policy_merge_request_bypass_events, :merge_request_diffs,
      column: :merge_request_diff_id, on_delete: :nullify
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :approval_policy_merge_request_bypass_events, :merge_request_diffs,
        column: :merge_request_diff_id
    end

    with_lock_retries do
      remove_column :approval_policy_merge_request_bypass_events, :merge_request_diff_id, if_exists: true
    end
  end
end
