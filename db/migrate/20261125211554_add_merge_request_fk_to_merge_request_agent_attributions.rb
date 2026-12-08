# frozen_string_literal: true

class AddMergeRequestFkToMergeRequestAgentAttributions < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  def up
    # rubocop:disable Migration/ForeignKeysToDestroyServiceTables -- this foreign key is recorded in
    # spec/support/database/destroy_service_foreign_keys_todo.yml
    add_concurrent_foreign_key :merge_request_agent_attributions, :merge_requests,
      column: :merge_request_id, on_delete: :cascade
    # rubocop:enable Migration/ForeignKeysToDestroyServiceTables
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :merge_request_agent_attributions, column: :merge_request_id
    end
  end
end
