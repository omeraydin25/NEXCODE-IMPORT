# frozen_string_literal: true

class PrepareTmpIndexForCleanupDualShardingKeysInNotes < Gitlab::Database::Migration[2.3]
  milestone '19.2'

  INDEX_NAME = :tmp_index_notes_on_id_with_namespace_and_project
  WHERE_CLAUSE = 'namespace_id IS NOT NULL AND project_id IS NOT NULL'

  def up
    prepare_async_index :notes, :id, name: INDEX_NAME, where: WHERE_CLAUSE
  end

  def down
    unprepare_async_index_by_name :notes, INDEX_NAME
  end
end
