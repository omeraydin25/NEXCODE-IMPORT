# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Destroys session files whose workflow was deleted or archived. Each row is destroyed on its own so its
    # object storage file is removed too, which a database cascade would skip.
    class CleanupSessionFilesWorker
      include ::ApplicationWorker
      include ::CronjobQueue

      BATCH_SIZE = 100
      MAX_RUNTIME = 4.minutes

      idempotent!
      deduplicate :until_executed
      urgency :low
      feature_category :duo_agent_platform
      data_consistency :sticky

      defer_on_database_health_signal :gitlab_main_org, [:duo_workflows_session_files], 1.minute

      def perform
        runtime_limiter = ::Gitlab::Metrics::RuntimeLimiter.new(MAX_RUNTIME)
        destroyed_count = 0

        # Batches over the plain table: each_batch on the joined scope looks up each bound in one unindexed query.
        SessionFile.each_batch(of: BATCH_SIZE) do |batch|
          [batch.orphaned, batch.for_archived_workflows].each do |files|
            files.each do |session_file|
              destroyed_count += 1 if destroy(session_file)
            end
          end

          break if runtime_limiter.over_time?
        end

        log_extra_metadata_on_done(:destroyed_count, destroyed_count)
        log_extra_metadata_on_done(:over_time, runtime_limiter.was_over_time?)
      end

      private

      # @note The file is removed before the row, so a failed removal keeps the row to retry on the next run
      #   instead of leaking the object. Removing a missing file is a no-op, so a retry after a failed row
      #   delete still succeeds.
      def destroy(session_file)
        session_file.file.remove!
        session_file.destroy!
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, session_file_id: session_file.id)
        false
      end
    end
  end
end
