# frozen_string_literal: true

class CreateSecretsManagerVariableMigrationRuns < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :secrets_manager_variable_migration_runs do |t|
      t.references :namespace,
        foreign_key: { on_delete: :cascade },
        null: false,
        index: { unique: true, name: 'uniq_idx_sm_variable_migration_runs_on_namespace_id' }
      t.bigint :user_id, index: { name: 'index_sm_variable_migration_runs_on_user_id' }
      t.timestamps_with_timezone null: false
      t.integer :state, limit: 2, null: false, default: 0
    end
  end
end
