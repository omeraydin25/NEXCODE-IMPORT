# frozen_string_literal: true

class AddIndexMlModelsOnDeletedOnAndId < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE_NAME = :ml_models
  INDEX_NAME = 'index_ml_models_on_deleted_on_and_id'

  def up
    add_concurrent_index TABLE_NAME, %i[deleted_on id], where: 'deleted_on IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name TABLE_NAME, INDEX_NAME
  end
end
