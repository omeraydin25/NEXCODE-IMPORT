# frozen_string_literal: true

# Moves an instance that still has auto mode "Off by default" to "On by default" and queues
# EnableInheritedDuoAutoMode, which moves the groups and projects that only hold the old default.
# "Always off" (locked), "On by default", and GitLab Dedicated instances are left alone and nothing is queued.
class QueueEnableInheritedDuoAutoMode < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  restrict_gitlab_migration gitlab_schema: :gitlab_main_org
  # The instance change and the queued migration commit together: `down` uses the queued migration as
  # proof that this migration changed the instance. Locks one row in each of two tables.
  skip_require_disable_ddl_transactions!

  MIGRATION = 'EnableInheritedDuoAutoMode'
  BATCH_SIZE = 10_000
  SUB_BATCH_SIZE = 100

  def up
    flipped = execute(<<~SQL).ntuples > 0
      UPDATE application_settings
      SET duo_auto_mode_enabled = TRUE
      WHERE id = (SELECT MAX(id) FROM application_settings)
        AND duo_auto_mode_enabled = FALSE
        AND lock_duo_auto_mode_enabled = FALSE
        AND gitlab_dedicated_instance = FALSE
      RETURNING id
    SQL

    return unless flipped

    # Settings an owner changes after this point are choices made under the new default and are kept.
    cutoff = Time.current.utc.iso8601(6)

    queue_batched_background_migration(
      MIGRATION, :namespaces, :id, cutoff,
      batch_size: BATCH_SIZE, sub_batch_size: SUB_BATCH_SIZE
    )
  end

  def down
    Gitlab::Database::BackgroundMigration::BatchedMigration.reset_column_information

    migrations = Gitlab::Database::BackgroundMigration::BatchedMigration
      .for_gitlab_schema(:gitlab_main_org)
      .where(job_class_name: MIGRATION, table_name: :namespaces, column_name: :id)

    migrations.each do |migration|
      # Once rows have moved, moving the instance back would leave them on under "Off by default".
      restore_instance_setting unless migration.batched_jobs.exists?

      delete_batched_background_migration(MIGRATION, :namespaces, :id, migration.job_arguments)
    end
  end

  private

  def restore_instance_setting
    execute(<<~SQL)
      UPDATE application_settings
      SET duo_auto_mode_enabled = FALSE
      WHERE id = (SELECT MAX(id) FROM application_settings)
        AND duo_auto_mode_enabled = TRUE
        AND lock_duo_auto_mode_enabled = FALSE
    SQL
  end
end
