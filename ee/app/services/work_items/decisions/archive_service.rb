# frozen_string_literal: true

module WorkItems
  module Decisions
    class ArchiveService < BaseService
      # rubocop:disable Lint/UselessMethodDefinition -- narrows decision to required keyword, unlike the base default
      def initialize(current_user:, decision:)
        super
      end
      # rubocop:enable Lint/UselessMethodDefinition

      def execute
        return ServiceResponse.error(message: _('Operation not allowed')) unless allowed?
        return ServiceResponse.error(message: moved_message) if work_item.moved?

        response = with_locked_decision do
          error = validate_archival
          next ServiceResponse.error(message: error) if error

          now = Time.current
          # update_columns: archived_at has no validations, and update! would
          # re-run unrelated ones on a record the archive never changes
          decision.update_columns(archived_at: now, updated_at: now)
          ServiceResponse.success(payload: { decision: decision })
        end
        return response if response.error?

        track_event

        response
      end

      private

      def required_ability
        :update_work_item_decision
      end

      def validate_archival
        return _('Decision is already archived') if decision.archived_at?

        _('Only resolved decisions can be archived') unless decision.resolved_at?
      end

      def track_event
        ::Gitlab::WorkItems::Instrumentation::TrackingService.track_decision_event(
          event: ::Gitlab::WorkItems::Instrumentation::EventActions::DECISION_ARCHIVE,
          decision: decision,
          current_user: current_user
        )
      end
    end
  end
end
