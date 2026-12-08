# frozen_string_literal: true

module WorkItems
  module Decisions
    class DeleteService < BaseService
      # rubocop:disable Lint/UselessMethodDefinition -- narrows decision to required keyword, unlike the base default
      def initialize(current_user:, decision:)
        super
      end
      # rubocop:enable Lint/UselessMethodDefinition

      def execute
        return ServiceResponse.error(message: _('Operation not allowed')) unless allowed?
        return ServiceResponse.error(message: moved_message) if work_item.moved?

        response = with_locked_decision do
          error = validate_deletion
          next ServiceResponse.error(message: error) if error

          decision.destroy!
          ServiceResponse.success(payload: { decision: decision })
        end
        return response if response.error?

        track_event

        response
      end

      private

      def required_ability
        :delete_work_item_decision
      end

      # Resolved decisions are part of the audit trail: they can only be
      # archived, or cascade-deleted with the work item
      def validate_deletion
        return _('Archived decisions cannot be deleted') if decision.archived_at?

        _('Resolved decisions cannot be deleted') if decision.resolved_at?
      end

      def track_event
        ::Gitlab::WorkItems::Instrumentation::TrackingService.track_decision_event(
          event: ::Gitlab::WorkItems::Instrumentation::EventActions::DECISION_DESTROY_UNRESOLVED,
          decision: decision,
          current_user: current_user
        )
      end
    end
  end
end
