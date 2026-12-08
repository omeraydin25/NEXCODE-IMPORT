# frozen_string_literal: true

class PrepareIndexMergeRequestAssigneesOnUserIdProjectIdAndMrId < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  INDEX_NAME = 'index_merge_request_assignees_on_user_id_project_id_and_mr_id'

  # @note Created synchronously in https://gitlab.com/gitlab-org/gitlab/-/work_items/642153
  def up
    prepare_async_index :merge_request_assignees, [:user_id, :project_id, :merge_request_id], name: INDEX_NAME
  end

  def down
    unprepare_async_index_by_name :merge_request_assignees, INDEX_NAME
  end
end
