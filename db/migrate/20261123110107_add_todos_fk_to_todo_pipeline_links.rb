# frozen_string_literal: true

class AddTodosFkToTodoPipelineLinks < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  disable_ddl_transaction!

  def up
    add_concurrent_foreign_key :todo_pipeline_links, :todos, column: :todo_id, on_delete: :cascade
  end

  def down
    with_lock_retries do
      remove_foreign_key_if_exists :todo_pipeline_links, column: :todo_id
    end
  end
end
