# frozen_string_literal: true

module API
  module Entities
    module Ai
      module ExternalAgents
        class ToolCallDecision < Grape::Entity
          expose :decision, documentation: {
            type: 'String', values: %w[allow ask deny], example: 'deny',
            desc: 'Whether the agent may run the tool call (`allow`), must ask the developer first (`ask`), ' \
              'or must not run it (`deny`).'
          }
          expose :message, documentation: {
            type: 'String', example: "Blocked by policy 'No rm -rf'",
            desc: 'The message of the policies that decided. `null` if the decision is `allow`.'
          }
        end
      end
    end
  end
end
