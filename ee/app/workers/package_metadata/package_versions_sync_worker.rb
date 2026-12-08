# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  class PackageVersionsSyncWorker
    include ApplicationWorker
    include CronjobQueue # rubocop:disable Scalability/CronWorkerContext -- Scheduled sync job; no per-request worker context needed
    include ExclusiveLeaseGuard
    include CronJitter

    DATA_TYPE = 'package_versions'

    data_consistency :always
    feature_category :software_composition_analysis
    urgency :low

    idempotent!
    sidekiq_options retry: false
    worker_has_external_dependencies!
    defer_on_database_health_signal :gitlab_pm, %i[pm_published_versions pm_snapshot_years], 10.minutes

    # @note `jittered` is false on the cron tick and true on the delayed re-enqueue.
    def perform(jittered = false)
      return unless should_run?
      return self.class.perform_in(jitter_offset, true) if apply_jitter? && !jittered

      try_obtain_lease do
        Ingestion::Sync.execute(data_type: DATA_TYPE, lease: exclusive_lease)
      end
    end

    private

    # @todo Gate on dependency firewall use: https://gitlab.com/gitlab-org/gitlab/-/work_items/639692
    def should_run?
      return false if Feature.disabled?(:sync_package_versions, :instance)
      return log_skip('running in development without PM_SYNC_IN_DEV=true') if blocked_in_development?

      true
    end

    def blocked_in_development?
      Rails.env.development? && ENV.fetch('PM_SYNC_IN_DEV', 'false') != 'true'
    end

    def log_skip(reason)
      Gitlab::AppJsonLogger.debug(
        Labkit::Fields::CLASS_NAME => self.class.name,
        message: "Package version sync worker skipped: #{reason}",
        event: 'package_version_sync',
        phase: 'worker_skipped'
      )
      false
    end

    # @note Matches the sync service lease length, which its stop signal measures from.
    def lease_timeout
      Ingestion::Sync.lease_timeout(DATA_TYPE)
    end
  end
end
