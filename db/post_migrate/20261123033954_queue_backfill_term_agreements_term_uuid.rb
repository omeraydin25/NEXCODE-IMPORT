# frozen_string_literal: true

class QueueBackfillTermAgreementsTermUuid < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  restrict_gitlab_migration gitlab_schema: :gitlab_main_cell_setting

  MIGRATION = "BackfillTermAgreementsTermUuid"
  BATCH_SIZE = 10_000
  SUB_BATCH_SIZE = 1_000

  def up
    queue_batched_background_migration(
      MIGRATION,
      :term_agreements,
      :id,
      batch_size: BATCH_SIZE,
      sub_batch_size: SUB_BATCH_SIZE
    )
  end

  def down
    delete_batched_background_migration(MIGRATION, :term_agreements, :id, [])
  end
end
