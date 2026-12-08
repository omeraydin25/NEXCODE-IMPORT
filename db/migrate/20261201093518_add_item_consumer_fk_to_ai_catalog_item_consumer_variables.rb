# frozen_string_literal: true

class AddItemConsumerFkToAiCatalogItemConsumerVariables < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  TABLE_NAME = :ai_catalog_item_consumer_variables

  def up
    # rubocop:disable Migration/ForeignKeysToDestroyServiceTables, Lint/RedundantCopDisableDirective -- handled by the EE-only Ai::Catalog::ItemConsumers::DestroyService
    add_concurrent_foreign_key TABLE_NAME, :ai_catalog_item_consumers,
      column: :ai_catalog_item_consumer_id, on_delete: :cascade
    # rubocop:enable Migration/ForeignKeysToDestroyServiceTables, Lint/RedundantCopDisableDirective
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists TABLE_NAME, :ai_catalog_item_consumers, column: :ai_catalog_item_consumer_id
    end
  end
end
