# frozen_string_literal: true

class AddIndexDuoWorkflowsWorkflowsOnRemoteNamespaceId < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  INDEX_NAME = 'index_duo_workflows_workflows_remote_namespace_id'

  def up
    add_concurrent_index :duo_workflows_workflows, :namespace_id,
      where: "namespace_id IS NOT NULL AND environment IN (2, 5) AND workflow_definition <> 'chat'",
      name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :duo_workflows_workflows, INDEX_NAME
  end
end
