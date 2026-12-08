# frozen_string_literal: true

class AddFkDuoWorkflowsWorkflowActivityEventsToWorkflows < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE = :duo_workflows_workflow_activity_events

  def up
    add_concurrent_foreign_key TABLE, :duo_workflows_workflows, column: :workflow_id, on_delete: :cascade
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists TABLE, column: :workflow_id
    end
  end
end
