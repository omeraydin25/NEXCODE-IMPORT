# frozen_string_literal: true

class CreateAiCatalogItemConsumerVariables < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  TABLE_NAME = :ai_catalog_item_consumer_variables
  UNIQUE_KEY_INDEX = 'index_ai_catalog_item_consumer_variables_on_consumer_id_and_key'
  PROJECT_INDEX = 'index_ai_catalog_item_consumer_variables_on_project_id'
  GROUP_INDEX = 'index_ai_catalog_item_consumer_variables_on_group_id'
  SHARDING_KEY_CONSTRAINT = 'check_ai_catalog_item_consumer_variables_sharding_key'
  VALUE_SIZE_CONSTRAINT = 'check_ai_catalog_item_consumer_variables_value_size'

  def up
    create_table :ai_catalog_item_consumer_variables, if_not_exists: true do |t|
      t.bigint :ai_catalog_item_consumer_id, null: false
      t.bigint :project_id
      t.bigint :group_id
      t.timestamps_with_timezone null: false
      t.boolean :masked, null: false, default: true
      t.text :key, null: false, limit: 255
      t.jsonb :value, null: false

      t.index [:ai_catalog_item_consumer_id, :key], unique: true, name: UNIQUE_KEY_INDEX
      t.index :project_id, name: PROJECT_INDEX
      t.index :group_id, name: GROUP_INDEX, where: 'group_id IS NOT NULL'
      t.check_constraint 'num_nonnulls(group_id, project_id) = 1', name: SHARDING_KEY_CONSTRAINT
      # Bounds the ciphertext; the model bounds the plaintext to 16 KB.
      t.check_constraint 'octet_length(value::text) <= 32768', name: VALUE_SIZE_CONSTRAINT
    end
  end

  def down
    drop_table TABLE_NAME, if_exists: true
  end
end
