# frozen_string_literal: true

module Ai
  module DapFactory
    # Marks a work item as a Software Factory work item, then sets the triage status of `.gitlab-dap-factory.yml`.
    # The status change starts triage. AI planning cannot be turned off, so all checks run before the first write.
    class SendWorkItemService
      include ::Gitlab::Utils::StrongMemoize

      # @param work_item [WorkItem]
      # @param current_user [User]
      def initialize(work_item, current_user:)
        @work_item = work_item
        @current_user = current_user
      end

      # @return [ServiceResponse] the work item in the payload on success
      # @raise [RateLimitedService::RateLimitedError] before the first write, when the user is throttled
      def execute
        refusal = state.send_refusal(current_user)
        return refusal if refusal

        check_rate_limit!

        agent_plan = ::WorkItems::AgentPlan.enable_ai_planning_for(work_item)
        return error(agent_plan.errors.full_messages.to_sentence, :ai_planning_not_enabled) if agent_plan.errors.any?

        track_ai_planning_enable if agent_plan.saved_change_to_ai_planning_enabled?

        set_triage_status
      end

      private

      attr_reader :work_item, :current_user

      def track_ai_planning_enable
        ::Gitlab::WorkItems::Instrumentation::TrackingService.track_ai_planning_enable(
          work_item: work_item, current_user: current_user, label: 'software_factory'
        )
      end

      # @note The status update counts toward the rate limit of work item updates. The check runs before the
      #   first write, so a throttled send changes nothing.
      def check_rate_limit!
        update_service.rate_limiter_scoped_and_keyed.rate_limit!(update_service)
      end

      def set_triage_status
        result = update_service.execute_without_rate_limiting(work_item)

        return error(Array(result[:message]).to_sentence, :status_not_set) unless result[:status] == :success

        # The status callback ignores a status that it cannot apply, and still reports success.
        updated = result[:work_item].reset
        return error(status_not_set_message, :status_not_set) unless updated.status_with_fallback.name == triage_status

        ServiceResponse.success(payload: { work_item: updated })
      end

      def update_service
        ::WorkItems::UpdateService.new(
          container: work_item.project,
          current_user: current_user,
          params: {},
          widget_params: { status_widget: { name: triage_status } }
        )
      end
      strong_memoize_attr :update_service

      def state
        ::Ai::DapFactory::WorkItemState.new(work_item)
      end
      strong_memoize_attr :state

      def triage_status
        state.triage_status
      end

      def error(message, reason)
        ServiceResponse.error(message: message, reason: reason)
      end

      def status_not_set_message
        format(s_('DapSoftwareFactory|The triage status %{status} was not set.'), status: triage_status)
      end
    end
  end
end
