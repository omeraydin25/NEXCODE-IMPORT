# frozen_string_literal: true

module Types
  module Ai
    module DuoWorkflows
      class AgentSessionActionEnum < BaseEnum
        graphql_name 'DuoWorkflowAgentSessionAction'
        description 'System note about what happened during a GitLab Duo Agent Platform session.'

        value 'STARTED', value: 'started', description: 'Session started.'
        value 'COMPLETED', value: 'completed', description: 'Session completed.'
        value 'FAILED', value: 'failed', description: 'Session failed.'
        value 'STOPPED', value: 'stopped', description: 'Session stopped.'
      end
    end
  end
end
