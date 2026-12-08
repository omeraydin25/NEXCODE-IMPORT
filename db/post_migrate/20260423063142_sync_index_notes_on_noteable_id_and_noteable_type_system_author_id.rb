# frozen_string_literal: true

class SyncIndexNotesOnNoteableIdAndNoteableTypeSystemAuthorId < Gitlab::Database::Migration[2.3]
  disable_ddl_transaction!

  milestone '19.0'

  INDEX_NAME = 'index_notes_on_noteable_id_and_noteable_type_system_author_id'

  def up
    add_concurrent_index :notes, [:noteable_id, :noteable_type, :system], name: INDEX_NAME, include: [:author_id]
  end

  def down
    remove_concurrent_index_by_name :notes, INDEX_NAME
  end
end
