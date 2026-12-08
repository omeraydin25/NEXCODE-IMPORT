# frozen_string_literal: true

class AddFkDuoWorkflowsWorkflowActivityEventsToEvents < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE = :duo_workflows_workflow_activity_events

  def up
    add_concurrent_foreign_key TABLE, :events, column: :event_id, on_delete: :cascade # rubocop:disable Migration/ForeignKeysToDestroyServiceTables -- link rows need no cleanup beyond the cascade; recorded in spec/support/database/destroy_service_foreign_keys_todo.yml
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists TABLE, column: :event_id
    end
  end
end
