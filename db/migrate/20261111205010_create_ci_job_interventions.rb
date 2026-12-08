# frozen_string_literal: true

class CreateCiJobInterventions < Gitlab::Database::Migration[2.4]
  include Gitlab::Database::PartitioningMigrationHelpers

  milestone '19.7'
  disable_ddl_transaction!

  def up
    create_table(
      :p_ci_job_interventions,
      primary_key: [:job_id, :partition_id],
      options: 'PARTITION BY LIST (partition_id)',
      if_not_exists: true
    ) do |t|
      t.bigint :partition_id, null: false
      t.bigint :job_id, null: false
      t.bigint :project_id, null: false
      t.bigint :user_id
      t.bigint :erased_by_id
      t.bigint :auto_canceled_by_id
      t.bigint :auto_canceled_by_partition_id
      t.datetime_with_timezone :canceled_at
      t.datetime_with_timezone :erased_at
      t.integer :cancellation_reason, limit: 2

      t.index :project_id, name: 'index_ci_job_interventions_on_project_id'
      t.index :user_id, name: 'index_ci_job_interventions_on_user_id'
      t.index :erased_by_id, name: 'index_ci_job_interventions_on_erased_by_id', where: 'erased_by_id IS NOT NULL'
      t.index :auto_canceled_by_id, name: 'index_ci_job_interventions_on_auto_canceled_by_id',
        where: 'auto_canceled_by_id IS NOT NULL'
    end
  end

  def down
    drop_table :p_ci_job_interventions
  end
end
