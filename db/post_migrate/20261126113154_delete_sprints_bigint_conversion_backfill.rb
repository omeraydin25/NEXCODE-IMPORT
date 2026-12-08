# frozen_string_literal: true

class DeleteSprintsBigintConversionBackfill < Gitlab::Database::Migration[2.4]
  restrict_gitlab_migration gitlab_schema: :gitlab_main_org
  milestone '19.7'

  MIGRATION = 'CopyColumnUsingBackgroundMigrationJob'
  JOB_ARGUMENTS = [%w[iterations_cadence_id], %w[iterations_cadence_id_convert_to_bigint]].freeze

  def up
    delete_batched_background_migration(MIGRATION, :sprints, :id, JOB_ARGUMENTS)
  end

  def down; end
end
