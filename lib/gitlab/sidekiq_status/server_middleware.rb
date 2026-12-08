# frozen_string_literal: true

module Gitlab
  module SidekiqStatus
    class ServerMiddleware
      def call(_worker, job, _queue)
        yield
      ensure
        # After an interruption jobs are bulk re-enqueued with a direct `lpush` that
        # does not re-add the jid, so only clear it once the job is truly finished.
        if !$!.is_a?(Sidekiq::Shutdown) && !job_will_retry?(job) && !job['deferred'] && status_key_may_exist?(job)
          Gitlab::SidekiqStatus.unset(job['jid'])
        end
      end

      private

      # @note The client middleware writes the key only for jobs carrying
      #   `status_expiration`, so a job without it has nothing to delete.
      def status_key_may_exist?(job)
        return true if job['status_expiration']

        Feature.disabled?(:sidekiq_status_unset_tracked_jobs_only, Feature.current_request)
      end

      def job_will_retry?(job)
        return false unless $!

        retry_setting = job['retry']
        return false unless retry_setting

        max_retries = if retry_setting.is_a?(Integer)
                        retry_setting
                      else
                        Sidekiq.default_configuration[:max_retries] || Sidekiq::JobRetry::DEFAULT_MAX_RETRY_ATTEMPTS
                      end

        return false if max_retries <= 0

        retry_count = job['retry_count'] || -1
        retry_count + 1 < max_retries
      end
    end
  end
end
