# frozen_string_literal: true

class AddForeignKeysToCiJobInterventions < Gitlab::Database::Migration[2.4]
  include Gitlab::Database::PartitioningMigrationHelpers::ForeignKeyHelpers

  milestone '19.7'
  disable_ddl_transaction!

  def up
    add_concurrent_partitioned_foreign_key :p_ci_job_interventions, :p_ci_pipelines,
      column: [:auto_canceled_by_partition_id, :auto_canceled_by_id],
      target_column: [:partition_id, :id],
      on_update: :cascade,
      on_delete: :nullify
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :p_ci_job_interventions, :p_ci_pipelines,
        column: [:auto_canceled_by_partition_id, :auto_canceled_by_id]
    end
  end
end
