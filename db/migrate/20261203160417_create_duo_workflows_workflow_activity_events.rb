# frozen_string_literal: true

class CreateDuoWorkflowsWorkflowActivityEvents < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE = :duo_workflows_workflow_activity_events

  def up
    create_table TABLE, if_not_exists: true do |t|
      t.bigint :workflow_id, null: false
      t.bigint :event_id, null: false
      t.bigint :project_id
      t.bigint :namespace_id
      t.timestamps_with_timezone null: false
      t.integer :link_type, limit: 2, null: false

      t.index [:workflow_id, :event_id, :link_type], unique: true,
        name: 'index_duo_wf_wf_act_events_on_workflow_id_and_event_id'
      t.index :event_id, name: 'index_duo_wf_wf_act_events_on_event_id'
      t.index :project_id, name: 'index_duo_wf_wf_act_events_on_project_id'
      t.index :namespace_id, name: 'index_duo_wf_wf_act_events_on_namespace_id'
    end

    add_multi_column_not_null_constraint TABLE, :project_id, :namespace_id
  end

  def down
    drop_table TABLE
  end
end
