# frozen_string_literal: true

module Gitlab
  module EventStore
    module Subscriptions
      class ArtifactRegistrySubscriptions < BaseSubscriptions
        def register
          [::GitlabSubscriptions::RenewedEvent, ::GitlabSubscriptions::RenewedCloudEvent].each do |event_class|
            store.subscribe ::ArtifactRegistry::BillingRenewalWorker,
              to: event_class,
              if: ->(event) { billing_state_driver_enabled?(event) }
          end
        end

        private

        def billing_state_driver_enabled?(event)
          organization_id = ::Namespace.id_in(event.event_data[:namespace_id]).pick(:organization_id)
          return false unless organization_id

          organization_id = ::ArtifactRegistry::TopLevelGroups.billing_organization_id(
            event.event_data[:namespace_id], organization_id)

          Feature.enabled?(:artifact_registry_billing_state_driver,
            ::Organizations::Organization.actor_from_id(organization_id))
        end
      end
    end
  end
end
