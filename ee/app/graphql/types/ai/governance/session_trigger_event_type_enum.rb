# frozen_string_literal: true

module Types
  module Ai
    module Governance
      class SessionTriggerEventTypeEnum < BaseEnum
        graphql_name 'AiGovernanceSessionTriggerEventType'
        description 'Event types that can start an AI governance session.'

        EXPERIMENTAL_EVENT_TYPES = ::Types::Ai::FlowTrigger::EventTypeEnum::EXPERIMENT_MILESTONES.keys.freeze

        ::Ai::FlowTrigger::EVENT_TYPES.each_key do |event_type|
          value event_type.to_s.upcase, value: event_type,
            description: "Session triggered by the `#{event_type}` event.",
            experiment: EXPERIMENTAL_EVENT_TYPES.include?(event_type) ? { milestone: '19.7' } : nil
        end

        # Not an EVENT_TYPES member: matches a NULL column, a session with no recorded trigger event.
        value 'NONE', value: :none, description: 'Session with no recorded trigger event.'
      end
    end
  end
end
