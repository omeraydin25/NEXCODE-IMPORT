# frozen_string_literal: true

module ArtifactRegistry
  # Reconciles the billing conditions of every provisioned namespace.
  class BillingStateRunWorker
    include ApplicationWorker
    include CronjobQueue # rubocop:disable Scalability/CronWorkerContext -- the run spans every organization

    data_consistency :sticky
    feature_category :artifact_registry
    urgency :low
    worker_has_external_dependencies!
    idempotent!
    # Longer than any realistic run, so a run that outlasts its interval drops the next tick.
    deduplicate :until_executed, ttl: 2.hours
    defer_on_database_health_signal :gitlab_main_org, [:artifact_registry_namespace_mappings], 1.minute

    def perform
      return unless Feature.enabled?(:artifact_registry_billing_state_crons, :instance, type: :ops)

      result = BillingStateDriverService.new(mode: :run).execute
      log_hash_metadata_on_done(result.payload[:counts])
    end
  end
end
