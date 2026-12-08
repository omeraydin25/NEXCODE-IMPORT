# frozen_string_literal: true

class QueueBackfillAiGovernanceSettingsOnProjectSettings < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org

  MIGRATION = "BackfillAiGovernanceSettingsOnProjectSettings"
  BATCH_SIZE = 50_000
  # On a production clone, a sub-batch that updates every row took 1.75 s at 1,000 rows and 1.0 s at 500.
  SUB_BATCH_SIZE = 250

  def up
    queue_batched_background_migration(
      MIGRATION,
      :project_settings,
      :project_id,
      batch_size: BATCH_SIZE,
      sub_batch_size: SUB_BATCH_SIZE
    )
  end

  # @note Only deletes the queued migration. Values it already copied stay.
  def down
    delete_batched_background_migration(MIGRATION, :project_settings, :project_id, [])
  end
end
