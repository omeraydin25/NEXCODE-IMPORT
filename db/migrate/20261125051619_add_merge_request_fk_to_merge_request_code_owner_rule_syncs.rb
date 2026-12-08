# frozen_string_literal: true

class AddMergeRequestFkToMergeRequestCodeOwnerRuleSyncs < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  TABLE_NAME = :merge_request_code_owner_rule_syncs

  def up
    # rubocop:disable Migration/ForeignKeysToDestroyServiceTables -- Issuable::DestroyService declares handles_removal_of :merge_request_code_owner_rule_syncs
    add_concurrent_foreign_key TABLE_NAME, :merge_requests, column: :merge_request_id, on_delete: :cascade
    # rubocop:enable Migration/ForeignKeysToDestroyServiceTables
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists TABLE_NAME, :merge_requests, column: :merge_request_id
    end
  end
end
