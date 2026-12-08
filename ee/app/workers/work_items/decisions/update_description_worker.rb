# frozen_string_literal: true

module WorkItems
  module Decisions
    class UpdateDescriptionWorker
      include ApplicationWorker
      include Gitlab::EventStore::Subscriber
      include Gitlab::ExclusiveLeaseHelpers

      StaleWorkItemError = Class.new(StandardError)

      LOCKED_RETRY_DELAY = 30.seconds

      data_consistency :sticky
      feature_category :team_planning
      worker_has_external_dependencies!
      idempotent!
      # Each retry makes another paid AI gateway request
      sidekiq_options retry: 3

      def handle_event(event)
        decision = ::WorkItems::Decision.find_by_id(event.event_data[:decision_id])
        user = event.current_user
        return unless decision && user

        # Serialized per work item so each run reads the description saved by the previous one
        in_lock(lease_key(decision), ttl: lease_ttl, retries: 0) do
          response = ::WorkItems::UpdateDescriptionFromDecisionService
            .new(decision: decision, current_user: user)
            .execute

          raise StaleWorkItemError, response.message if response.reason == :stale_work_item

          log_extra_metadata_on_done(:update_description_error, response.message) if response.error?
        end
      rescue FailedToObtainLockError
        handle_event_in(LOCKED_RETRY_DELAY, event)
      rescue ActiveRecord::RecordNotFound
        raise if ::WorkItem.id_in(decision.work_item_id).exists?
      end

      private

      def lease_key(decision)
        "work_items:decisions:update_description:#{decision.work_item_id}"
      end

      def lease_ttl
        (::WorkItems::UpdateDescriptionFromDecisionService::MAX_ATTEMPTS * ::Gitlab::AiGateway.timeout) + 1.minute
      end
    end
  end
end
