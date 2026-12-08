# frozen_string_literal: true

module ArtifactRegistry
  # Lifts a suspension as soon as a subscription renews, instead of at the next scheduled run.
  class BillingRenewalWorker
    include Gitlab::EventStore::Subscriber

    data_consistency :sticky
    feature_category :artifact_registry
    urgency :low
    worker_has_external_dependencies!
    idempotent!
    defer_on_database_health_signal :gitlab_main_org, [:artifact_registry_namespace_mappings], 1.minute

    # @note Both renewal events carry the namespace in event_data, so one handler serves either.
    def handle_event(event)
      namespace = ::Namespace.find_by_id(event.event_data[:namespace_id])
      return unless namespace

      organization_id = TopLevelGroups.billing_organization_id(namespace.id, namespace.organization_id)
      mappings = NamespaceMapping.for_organization_id(organization_id)
      return unless mappings.exists?

      result = BillingStateDriverService.new(mode: :renewal, mappings: mappings).execute
      log_hash_metadata_on_done(result.payload[:counts])
    end
  end
end
