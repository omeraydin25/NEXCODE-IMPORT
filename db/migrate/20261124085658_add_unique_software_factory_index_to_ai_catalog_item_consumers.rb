# frozen_string_literal: true

class AddUniqueSoftwareFactoryIndexToAiCatalogItemConsumers < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  INDEX_NAME = 'idx_ai_catalog_item_consumers_on_project_id_software_factory'

  def up
    add_concurrent_index :ai_catalog_item_consumers, :project_id,
      unique: true, where: 'software_factory', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :ai_catalog_item_consumers, INDEX_NAME
  end
end
