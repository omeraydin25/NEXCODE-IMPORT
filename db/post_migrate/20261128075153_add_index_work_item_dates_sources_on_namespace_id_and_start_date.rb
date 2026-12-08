# frozen_string_literal: true

# Reversibility tested by migrating up and down against the current GitLab schema on PostgreSQL.
class AddIndexWorkItemDatesSourcesOnNamespaceIdAndStartDate < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  milestone '19.7'

  TABLE_NAME = :work_item_dates_sources
  INDEX_NAME = 'index_work_item_dates_sources_on_namespace_id_and_start_date'

  def up
    add_concurrent_index TABLE_NAME, %i[namespace_id start_date], where: 'start_date IS NOT NULL', name: INDEX_NAME
  end

  def down
    remove_concurrent_index_by_name TABLE_NAME, INDEX_NAME
  end
end
