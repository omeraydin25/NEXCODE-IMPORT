# frozen_string_literal: true

class AddFactoryConsumerForeignKeyToAiFlowTriggers < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  def up
    # rubocop:disable Migration/ForeignKeysToDestroyServiceTables, Lint/RedundantCopDisableDirective -- in destroy_service_foreign_keys_todo.yml until Disable (https://gitlab.com/gitlab-org/gitlab/-/work_items/641244) removes the triggers first. The destroy service is EE-only, so the cop is silent in FOSS
    add_concurrent_foreign_key :ai_flow_triggers, :ai_catalog_item_consumers,
      column: :factory_consumer_id, on_delete: :cascade
    # rubocop:enable Migration/ForeignKeysToDestroyServiceTables, Lint/RedundantCopDisableDirective
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :ai_flow_triggers, column: :factory_consumer_id
    end
  end
end
