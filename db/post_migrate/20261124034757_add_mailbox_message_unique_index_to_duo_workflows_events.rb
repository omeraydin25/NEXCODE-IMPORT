# frozen_string_literal: true

class AddMailboxMessageUniqueIndexToDuoWorkflowsEvents < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  TABLE_NAME = :duo_workflows_events
  INDEX_NAME = 'i_duo_workflows_events_mailbox_on_workflow_id_correlation_id'

  def up
    # 6 is the `mailbox_message` event type. No row has it yet, so the index cannot find duplicates.
    add_concurrent_index TABLE_NAME, [:workflow_id, :correlation_id_value],
      unique: true, where: 'event_type = 6', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name TABLE_NAME, INDEX_NAME
  end
end
