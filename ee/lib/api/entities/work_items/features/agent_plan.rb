# frozen_string_literal: true

module API
  module Entities
    module WorkItems
      module Features
        class AgentPlan < Grape::Entity
          expose :ai_planning_enabled?,
            as: :ai_planning_enabled,
            documentation: { type: 'Boolean', example: true }

          expose :has_content?,
            as: :has_content,
            documentation: { type: 'Boolean', example: true }

          expose :readiness_score,
            documentation: {
              type: 'Integer', example: 85,
              desc: 'Readiness score of the agent plan, from 0 to 100. ' \
                'Requires the `workplan` feature flag for the root namespace.'
            },
            expose_nil: true
        end
      end
    end
  end
end
