# frozen_string_literal: true

module ArtifactRegistry
  # Runs the daily air-gapped usage run of a Self-Managed instance.
  class AirGappedUsageCronWorker
    include ApplicationWorker
    include CronjobQueue # rubocop:disable Scalability/CronWorkerContext -- reads the usage of every namespace on the instance, so no context applies

    data_consistency :sticky
    feature_category :artifact_registry
    urgency :low
    worker_has_external_dependencies!
    idempotent!
    deduplicate :until_executed
    defer_on_database_health_signal :gitlab_main_cell_local, [:billable_usage_daily_namespace_aggregates], 1.minute

    def perform
      response = ::ArtifactRegistry::AirGappedUsageService.new.execute
      log_hash_metadata_on_done(response.payload.merge(status: response.status, reason: response.reason).compact)

      nil
    end
  end
end
