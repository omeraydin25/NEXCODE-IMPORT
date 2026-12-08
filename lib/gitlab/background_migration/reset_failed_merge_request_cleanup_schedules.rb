# frozen_string_literal: true

module Gitlab
  module BackgroundMigration
    class ResetFailedMergeRequestCleanupSchedules < BatchedMigrationJob
      cursor :merge_request_id

      operation_name :reset_failed_merge_request_cleanup_schedules
      feature_category :code_review_workflow

      def perform
        each_sub_batch do |sub_batch|
          # The sub-batch carries ORDER BY and LIMIT, so pick its keys first and filter by status outside.
          # failed_count goes back to 0 so the worker gets its full immediate-retry budget before backing off.
          sub_batch.klass
            .where(merge_request_id: sub_batch.select(:merge_request_id))
            .where(status: 3)
            .update_all(status: 0, scheduled_at: Time.current, failed_count: 0)
        end
      end
    end
  end
end
