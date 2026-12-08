# frozen_string_literal: true

class AddIndexAiGovernanceSessionsOnTriggeredNamespaceStartedAt < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  INDEX_NAME = 'i_ai_governance_sessions_triggered_on_namespace_started_at_id'

  def up
    add_concurrent_index :ai_governance_sessions, [:namespace_id, :session_started_at, :id, :trigger_event_type],
      where: 'trigger_event_type IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :ai_governance_sessions, INDEX_NAME
  end
end
