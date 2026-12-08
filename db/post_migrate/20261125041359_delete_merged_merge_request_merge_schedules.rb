# frozen_string_literal: true

class DeleteMergedMergeRequestMergeSchedules < Gitlab::Database::Migration[2.4]
  disable_ddl_transaction!

  restrict_gitlab_migration gitlab_schema: :gitlab_main_org

  milestone '19.7'

  BATCH_SIZE = 200
  MERGED_STATE_ID = 3

  class MergeSchedule < MigrationRecord
    include EachBatch

    self.table_name = 'merge_request_merge_schedules'
  end

  def up
    MergeSchedule.each_batch(of: BATCH_SIZE) do |relation|
      relation
        .where(
          'EXISTS (SELECT 1 FROM merge_requests WHERE merge_requests.id = ' \
            'merge_request_merge_schedules.merge_request_id AND merge_requests.state_id = ?)',
          MERGED_STATE_ID
        )
        .delete_all
    end
  end

  def down
    # no-op: a merged merge request can't be merged again, so its schedule is never read.
  end
end
