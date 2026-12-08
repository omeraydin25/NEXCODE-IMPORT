# frozen_string_literal: true

class CreateTodoPipelineLinks < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :todo_pipeline_links, id: false do |t|
      t.bigint :todo_id, primary_key: true, default: nil
      t.bigint :project_id, null: false
      t.bigint :pipeline_id, null: false

      t.index :project_id
      t.index :pipeline_id
    end
  end
end
