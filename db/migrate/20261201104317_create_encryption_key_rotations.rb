# frozen_string_literal: true

class CreateEncryptionKeyRotations < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :encryption_key_rotations do |t|
      t.timestamps_with_timezone null: false
      t.datetime_with_timezone :completed_at
      t.integer :key_family, limit: 2, null: false
      t.text :rotation_id, null: false, limit: 64

      t.index [:key_family, :rotation_id], unique: true
    end
  end
end
