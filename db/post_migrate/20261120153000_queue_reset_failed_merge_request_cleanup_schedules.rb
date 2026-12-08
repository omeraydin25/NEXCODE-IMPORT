# frozen_string_literal: true

class QueueResetFailedMergeRequestCleanupSchedules < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  restrict_gitlab_migration gitlab_schema: :gitlab_main_org

  MIGRATION = "ResetFailedMergeRequestCleanupSchedules"
  BATCH_SIZE = 10000
  SUB_BATCH_SIZE = 500

  def up
    queue_batched_background_migration(
      MIGRATION,
      :merge_request_cleanup_schedules,
      :merge_request_id,
      batch_size: BATCH_SIZE,
      sub_batch_size: SUB_BATCH_SIZE
    )
  end

  def down
    delete_batched_background_migration(MIGRATION, :merge_request_cleanup_schedules, :merge_request_id, [])
  end
end
