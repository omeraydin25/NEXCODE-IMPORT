# frozen_string_literal: true

class AddUniqueSoftwareFactoryIndexToAiCatalogItems < Gitlab::Database::Migration[2.4]
  milestone '19.7'
  disable_ddl_transaction!

  INDEX_NAME = 'index_ai_catalog_items_on_project_id_software_factory_unique'

  # @note item_type 6 is the Software Factory type.
  def up
    add_concurrent_index :ai_catalog_items, :project_id,
      unique: true, where: 'item_type = 6 AND deleted_at IS NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name :ai_catalog_items, INDEX_NAME
  end
end
