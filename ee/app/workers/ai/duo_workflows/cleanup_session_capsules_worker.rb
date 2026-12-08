# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class CleanupSessionCapsulesWorker
      include ::ApplicationWorker
      include ::CronjobQueue

      BATCH_SIZE = 100
      MAX_RUNTIME = 3.minutes
      CURSOR_KEY = 'ai_duo_workflows_cleanup_session_capsules_worker:last_id'
      CURSOR_TTL = 1.day

      idempotent!
      urgency :low
      feature_category :duo_agent_platform
      data_consistency :sticky

      defer_on_database_health_signal :gitlab_main_org, [:duo_workflows_session_capsules], 1.minute

      def perform
        runtime_limiter = Gitlab::Metrics::RuntimeLimiter.new(MAX_RUNTIME)

        marked = mark_expired(runtime_limiter)
        destroyed, failed = destroy_pending(runtime_limiter)

        log_extra_metadata_on_done(:marked_count, marked)
        log_extra_metadata_on_done(:destroyed_count, destroyed)
        log_extra_metadata_on_done(:failed_count, failed)
      end

      private

      def mark_expired(runtime_limiter)
        total = 0

        loop do
          marked = SessionCapsule.mark_expired_for_destruction(limit: BATCH_SIZE)
          total += marked

          break if marked < BATCH_SIZE || runtime_limiter.over_time?
        end

        total
      end

      # @note A run that hits the time limit resumes after its last capsule, so capsules whose
      #   removal keeps failing are retried once per pass, not first on every run.
      def destroy_pending(runtime_limiter)
        destroyed = 0
        failed = 0
        start_id = cursor
        last_id = start_id
        stopped = false

        iterator = Gitlab::Pagination::Keyset::Iterator.new(
          scope: SessionCapsule.pending_destruction.order_by_id_asc,
          cursor: start_id.nonzero? ? { id: start_id } : {}
        )

        iterator.each_batch(of: BATCH_SIZE) do |batch|
          batch.each do |capsule|
            if destroy_capsule(capsule)
              destroyed += 1
            else
              failed += 1
            end

            last_id = capsule.id
            stopped = runtime_limiter.over_time?
            break if stopped
          end

          break if stopped
        end

        stopped ? save_cursor(last_id) : reset_cursor

        log_extra_metadata_on_done(:resumed_after_id, start_id.nonzero?)
        log_extra_metadata_on_done(:stopped_after_id, (last_id if stopped))

        [destroyed, failed]
      end

      def cursor
        Gitlab::Redis::SharedState.with { |redis| redis.get(CURSOR_KEY) }.to_i
      end

      def save_cursor(last_id)
        Gitlab::Redis::SharedState.with { |redis| redis.set(CURSOR_KEY, last_id, ex: CURSOR_TTL.to_i) }
      end

      def reset_cursor
        Gitlab::Redis::SharedState.with { |redis| redis.del(CURSOR_KEY) }
      end

      # @note Removes the file before the row, so a failed storage call leaves the row
      #   pending_destruction for the next run instead of losing track of the file.
      def destroy_capsule(capsule)
        capsule.file.remove!
        capsule.destroy!

        true
      rescue StandardError => e
        Gitlab::ErrorTracking.track_exception(e, session_capsule_id: capsule.id)

        false
      end
    end
  end
end
