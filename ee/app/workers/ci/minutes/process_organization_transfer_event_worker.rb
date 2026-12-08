# frozen_string_literal: true

module Ci
  module Minutes
    class ProcessOrganizationTransferEventWorker
      include Gitlab::EventStore::Subscriber
      include PipelineBackgroundQueue

      idempotent!
      deduplicate :until_executing, including_scheduled: true
      data_consistency :sticky

      def self.dispatch?(event)
        event.event_data.values_at(:old_organization_id, :new_organization_id).any? do |organization_id|
          organization_billing?(organization_id)
        end
      end

      def handle_event(event)
        ::Group.find_by_id(event.event_data[:group_id]).try do |group|
          ::Ci::Minutes::RefreshCachedDataService.new(group).execute
        end

        # The group's usage no longer counts toward its old Organization's pool.
        old_organization_pool_namespace(event).try do |namespace|
          ::Ci::Minutes::RefreshCachedDataService.new(namespace).execute
        end
      end

      def self.organization_billing?(organization_id)
        return false if ::Organizations::Organization.default?(organization_id)

        ::Feature.enabled?(:organization_billing, ::Organizations::Organization.actor_from_id(organization_id))
      end
      private_class_method :organization_billing?

      private

      # @return [Group, nil] a top-level group in the old Organization that reads its pool. The billing namespace
      #   follows the subscription, so it has left too when the nominated group is the one transferred.
      def old_organization_pool_namespace(event)
        organization_id = event.event_data[:old_organization_id]
        billing_namespace = ::Organizations::Organization.find_by_id(organization_id)&.billing_namespace
        return unless billing_namespace
        return billing_namespace if billing_namespace.organization_id == organization_id

        ::Group.in_organization(organization_id).top_level.first
      end
    end
  end
end
