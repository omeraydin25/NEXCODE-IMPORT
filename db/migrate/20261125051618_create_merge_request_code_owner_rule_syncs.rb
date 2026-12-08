# frozen_string_literal: true

class CreateMergeRequestCodeOwnerRuleSyncs < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  TABLE_NAME = :merge_request_code_owner_rule_syncs
  PROJECT_INDEX_NAME = 'index_merge_request_code_owner_rule_syncs_on_project_id'

  def up
    create_table TABLE_NAME, id: false, if_not_exists: true do |t|
      t.bigint :merge_request_id, primary_key: true, default: nil
      t.bigint :project_id, null: false
      t.bigint :merge_request_diff_id
      t.timestamps_with_timezone null: false

      t.index :project_id, name: PROJECT_INDEX_NAME
    end
  end

  def down
    drop_table TABLE_NAME, if_exists: true
  end
end
