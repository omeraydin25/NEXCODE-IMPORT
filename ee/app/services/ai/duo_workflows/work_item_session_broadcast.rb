# frozen_string_literal: true

module Ai
  module DuoWorkflows
    class WorkItemSessionBroadcast
      def initialize(workflow)
        @workflow = workflow
      end

      def applicable?
        workflow.issue_id.present? && !workflow.chat?
      end

      def execute
        return unless applicable?
        return unless ::Feature.enabled?(:work_items_realtime_ai_sessions, workflow.resource_parent.root_ancestor)
        return unless workflow.resource_parent.licensed_feature_available?(:ai_workflows)

        worker = ::WorkItems::BroadcastAiSessionChangeWorker
        worker.perform_in(worker::DELAY, workflow.issue_id)
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(e, workflow_id: workflow.id)
      end

      private

      attr_reader :workflow
    end
  end
end
