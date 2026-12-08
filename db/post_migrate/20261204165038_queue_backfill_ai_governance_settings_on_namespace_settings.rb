# frozen_string_literal: true

class QueueBackfillAiGovernanceSettingsOnNamespaceSettings < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org

  MIGRATION = "BackfillAiGovernanceSettingsOnNamespaceSettings"
  BATCH_SIZE = 10_000
  SUB_BATCH_SIZE = 500

  def up
    queue_batched_background_migration(
      MIGRATION,
      :namespace_settings,
      :namespace_id,
      batch_size: BATCH_SIZE,
      sub_batch_size: SUB_BATCH_SIZE
    )
  end

  # @note Only deletes the queued migration. Values it already copied stay.
  def down
    delete_batched_background_migration(MIGRATION, :namespace_settings, :namespace_id, [])
  end
end
