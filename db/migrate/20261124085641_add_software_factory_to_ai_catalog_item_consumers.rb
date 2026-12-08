# frozen_string_literal: true

class AddSoftwareFactoryToAiCatalogItemConsumers < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :ai_catalog_item_consumers, :software_factory, :boolean, default: false, null: false
  end
end
