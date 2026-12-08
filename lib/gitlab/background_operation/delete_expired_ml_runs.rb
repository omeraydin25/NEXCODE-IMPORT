# frozen_string_literal: true

module Gitlab
  module BackgroundOperation
    # Deletes the ML experiment tracking runs that are older than the retention period and that no model version uses.
    class DeleteExpiredMlRuns < BaseOperationWorker
      MAX_RUNTIME = 4.minutes # a job ends within its 6-minute lease
      # created_at is set before the insert takes its id, so runs created at the same time can have crossed ids.
      ID_BOUND_MARGIN = 1.hour
      # Deleted and marked rows of one job, the slice size of Ml::DestroyExperimentWorker between health checks.
      MAX_ROWS = 25_000
      # Marked package files of one job, the marking budget of Ml::DestroyExperimentWorker.
      MAX_MARKED_ROWS = 5_000

      operation_name :delete_all
      feature_category :mlops
      cursor :id

      scope_to ->(relation) { expired_runs(relation) }
      reset_cursor!

      def perform
        cutoff = retention_cutoff
        return unless cutoff

        runtime_limiter = Gitlab::Metrics::RuntimeLimiter.new(MAX_RUNTIME)
        deleted_rows = 0
        marked_rows = 0
        last_id = nil

        each_sub_batch do |sub_batch|
          break if stop_reason(runtime_limiter, deleted_rows, marked_rows)

          ids = sub_batch.pluck(:id) # rubocop:disable CodeReuse/ActiveRecord -- ids of one sub-batch
          next 0 if ids.empty?

          # Checked again, so a run updated since the batch query stays.
          candidates = ::Ml::Candidate.id_in(ids).not_updated_since(cutoff)
          service = ::Ml::DeleteRunsService.new(candidates, runtime_limiter: runtime_limiter,
            max_rows: MAX_ROWS - deleted_rows - marked_rows,
            max_marked_rows: MAX_MARKED_ROWS - marked_rows)
          service.execute
          deleted_rows += service.deleted_rows
          marked_rows += service.marked_rows
          last_id = ids.max
          service.deleted_rows
        end

        reason = stop_reason(runtime_limiter, deleted_rows, marked_rows)
        log_left_for_next_run(reason, last_id, deleted_rows, marked_rows) if reason
      end

      private

      # @note Ids grow with created_at, so the id bound ends the walk near the cutoff. GREATEST keeps the planner off
      #   the partial index, which would read every run below the cutoff for each batch.
      def expired_runs(relation)
        cutoff = retention_cutoff
        last_id = cutoff && ::Ml::Candidate.last_id_without_model_version_created_before(cutoff + ID_BOUND_MARGIN)
        return relation.none unless last_id

        relation
          .where(model_version_id: nil, id: ..last_id) # rubocop:disable CodeReuse/ActiveRecord -- Specific use-case
          .where('GREATEST(created_at, updated_at) < ?', cutoff) # rubocop:disable CodeReuse/ActiveRecord -- Specific use-case
      end

      def stop_reason(runtime_limiter, deleted_rows, marked_rows)
        if runtime_limiter.over_time?
          :runtime
        elsif marked_rows >= MAX_MARKED_ROWS
          :marking_budget
        elsif deleted_rows + marked_rows >= MAX_ROWS
          :row_budget
        end
      end

      def log_left_for_next_run(reason, last_id, deleted_rows, marked_rows)
        Gitlab::AppLogger.info(
          Labkit::Fields::LOG_MESSAGE => 'ML runs left for the next run of the retention operation',
          Labkit::Fields::CLASS_NAME => self.class.name,
          stop_reason: reason.to_s,
          last_processed_id: last_id,
          deleted_rows: deleted_rows,
          marked_rows: marked_rows
        )
      end

      # @note Returns nil before the first deletion time, so runs that existed when retention was turned on get one
      #   full period from that day.
      def retention_cutoff
        return unless Feature.enabled?(:ml_delete_expired_experiment_runs, :instance)

        settings = Gitlab::CurrentSettings.current_application_settings
        return unless settings.ml_experiment_tracking_run_retention_days > 0
        return unless settings.ml_experiment_tracking_run_first_deletion_at&.past?

        settings.ml_experiment_tracking_run_retention_days.days.ago
      end
    end
  end
end
