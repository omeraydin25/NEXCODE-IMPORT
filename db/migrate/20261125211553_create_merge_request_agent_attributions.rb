# frozen_string_literal: true

class CreateMergeRequestAgentAttributions < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    create_table :merge_request_agent_attributions do |t|
      # One agent per merge request. The unique index also serves the foreign key.
      t.bigint :merge_request_id, null: false, index: { unique: true }
      t.bigint :project_id, null: false, index: true
      # Indexed for the loose foreign key to users.
      t.bigint :agent_user_id, null: false, index: true
      t.datetime_with_timezone :created_at, null: false
    end
  end
end
