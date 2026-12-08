# frozen_string_literal: true

class AddFactoryKeyToAiFlowTriggers < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  def up
    with_lock_retries do
      add_column :ai_flow_triggers, :factory_key, :text, if_not_exists: true
    end

    add_text_limit :ai_flow_triggers, :factory_key, 64
  end

  def down
    with_lock_retries do
      remove_column :ai_flow_triggers, :factory_key, if_exists: true
    end
  end
end
