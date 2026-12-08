# frozen_string_literal: true

class CreateSecretsManagerVariableMigrationItems < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :secrets_manager_variable_migration_items do |t|
      t.references :run,
        foreign_key: { to_table: :secrets_manager_variable_migration_runs, on_delete: :cascade },
        null: false,
        index: false
      t.bigint :namespace_id, null: false, index: { name: 'index_sm_variable_migration_items_on_namespace_id' }
      t.bigint :variable_id, null: false
      t.timestamps_with_timezone null: false
      t.integer :state, limit: 2, null: false, default: 0
      t.integer :failure_reason, limit: 2
      t.integer :variable_type, limit: 2, null: false, default: 1
      t.text :variable_key, null: false, limit: 255
      t.text :variable_environment_scope, null: false, limit: 512
      t.text :secret_name, null: false, limit: 255
      t.text :secret_branch, null: false, limit: 512

      t.index [:run_id, :id], name: 'index_sm_variable_migration_items_on_run_id_and_id'
    end
  end
end
