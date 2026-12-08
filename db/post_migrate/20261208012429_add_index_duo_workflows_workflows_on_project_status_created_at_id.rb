# frozen_string_literal: true

class AddIndexDuoWorkflowsWorkflowsOnProjectStatusCreatedAtId < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  INDEX_NAME = 'index_duo_workflows_workflows_project_status_created_at_id'

  def up
    add_concurrent_index :duo_workflows_workflows, [:project_id, :status, :created_at, :id],
      order: { created_at: :desc, id: :desc },
      where: "environment IN (2, 5) AND workflow_definition <> 'chat'",
      name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :duo_workflows_workflows, INDEX_NAME
  end
end
