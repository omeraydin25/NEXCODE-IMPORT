# frozen_string_literal: true

class RemoveOrphanedReadinessScoreFoundationalFlow < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org

  milestone '19.7'

  FLOW_REFERENCE = 'readiness_score/v1'

  def up
    item_ids = define_batchable_model('ai_catalog_items')
      .where(foundational_flow_reference: FLOW_REFERENCE)
      .pluck(:id)
    return if item_ids.empty?

    # Child consumers and flow triggers are removed by ON DELETE CASCADE.
    define_batchable_model('ai_catalog_item_consumers').where(ai_catalog_item_id: item_ids).delete_all
    define_batchable_model('enabled_foundational_flows').where(catalog_item_id: item_ids).delete_all

    # Soft delete: duo_workflows_workflows reference the item with ON DELETE SET NULL, so removing the row
    # would unlink session history. Clearing the reference stops it counting as a foundational flow.
    define_batchable_model('ai_catalog_items')
      .where(id: item_ids)
      .update_all('deleted_at = COALESCE(deleted_at, NOW()), foundational_flow_reference = NULL, updated_at = NOW()')
  end

  def down
    # no-op: the deleted rows cannot be restored
  end
end
