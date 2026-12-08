# frozen_string_literal: true

class AddIndexDuoWorkflowsWorkflowsOnMergeRequestDefinitionAndId < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  milestone '19.7'

  INDEX_NAME = 'index_duo_workflows_on_merge_request_definition_and_id'

  def up
    add_concurrent_index :duo_workflows_workflows, [:merge_request_id, :workflow_definition, :id],
      where: 'merge_request_id IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :duo_workflows_workflows, INDEX_NAME
  end
end
