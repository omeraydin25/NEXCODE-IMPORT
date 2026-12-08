# frozen_string_literal: true

module ArtifactRegistry
  # Runs the hourly connected usage run of a Self-Managed or Dedicated instance.
  class ConnectedUsageCronWorker
    include ApplicationWorker
    include CronjobQueue # rubocop:disable Scalability/CronWorkerContext -- reads the usage of every namespace on the instance, so no context applies

    data_consistency :sticky
    feature_category :artifact_registry
    urgency :low
    worker_has_external_dependencies!
    idempotent!
    deduplicate :until_executed, ttl: 2.hours
    defer_on_database_health_signal :gitlab_main_cell_local, [:artifact_registry_connected_usage_bounds], 1.minute

    # @return [void]
    def perform
      response = ::ArtifactRegistry::ConnectedUsageService.new.execute
      log_hash_metadata_on_done(response.payload.merge(status: response.status, reason: response.reason).compact)

      nil
    end
  end
end
