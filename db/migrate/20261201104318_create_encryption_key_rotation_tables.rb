# frozen_string_literal: true

class CreateEncryptionKeyRotationTables < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :encryption_key_rotation_tables do |t|
      t.references :encryption_key_rotation, null: false, index: false,
        foreign_key: { on_delete: :cascade }
      t.timestamps_with_timezone null: false
      t.integer :last_finished_pass, limit: 2
      t.integer :status, limit: 2
      t.integer :passes_with_rows, limit: 2, array: true, null: false, default: []
      t.text :table_name, null: false, limit: 63

      t.index [:encryption_key_rotation_id, :table_name], unique: true,
        name: 'index_encryption_key_rotation_tables_on_rotation_and_table'
    end
  end
end
