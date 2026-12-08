# frozen_string_literal: true

module Ai
  module DuoWorkflows
    # Carries the turn's final checkpoint, so a delivery after the next turn started
    # still posts this turn's answer.
    class WorkflowTurnEndedEvent < ::Gitlab::EventStore::CloudEvent
      event_category :duo_agent_platform
      event_type :workflow_turn_ended

      class << self
        def build(workflow:, final_checkpoint_thread_ts:)
          build_cloud_event(
            source: "ai/duo_workflows/workflows/#{workflow.id}",
            subject: "ai/duo_workflows/workflows/#{workflow.id}",
            event_data: {
              workflow_id: workflow.id,
              final_checkpoint_thread_ts: final_checkpoint_thread_ts
            }
          )
        end
      end

      def data_schema
        {
          'type' => 'object',
          'required' => %w[workflow_id final_checkpoint_thread_ts],
          'properties' => {
            'workflow_id' => { 'type' => 'integer' },
            'final_checkpoint_thread_ts' => { 'type' => 'string' }
          },
          'additionalProperties' => false
        }
      end
    end
  end
end
