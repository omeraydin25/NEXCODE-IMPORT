# frozen_string_literal: true

class AddMailboxCorrelationIdCheckToDuoWorkflowsEvents < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  TABLE_NAME = :duo_workflows_events
  CONSTRAINT_NAME = 'check_duo_workflows_events_mailbox_correlation_id'

  def up
    add_check_constraint TABLE_NAME,
      'event_type <> 6 OR (correlation_id_value IS NOT NULL AND correlation_id_value = lower(correlation_id_value))',
      CONSTRAINT_NAME
  end

  def down
    remove_check_constraint TABLE_NAME, CONSTRAINT_NAME
  end
end
