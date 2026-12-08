# frozen_string_literal: true

class AddNamespaceFkToSecretsManagerVariableMigrationItems < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  def up
    add_concurrent_foreign_key :secrets_manager_variable_migration_items, :namespaces,
      column: :namespace_id,
      on_delete: :cascade
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :secrets_manager_variable_migration_items, column: :namespace_id
    end
  end
end
