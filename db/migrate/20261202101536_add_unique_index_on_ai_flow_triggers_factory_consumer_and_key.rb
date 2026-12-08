# frozen_string_literal: true

class AddUniqueIndexOnAiFlowTriggersFactoryConsumerAndKey < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  INDEX_NAME = 'index_ai_flow_triggers_on_factory_consumer_id_and_factory_key'

  def up
    add_concurrent_index :ai_flow_triggers, [:factory_consumer_id, :factory_key],
      unique: true, where: 'factory_consumer_id IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :ai_flow_triggers, INDEX_NAME
  end
end
