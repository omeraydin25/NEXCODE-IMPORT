# frozen_string_literal: true

module Types
  module Ai
    module DuoWorkflows
      class MessageKindEnum < BaseEnum
        graphql_name 'DuoMessageKind'
        description 'Kind of a message in a GitLab Duo Agent Platform session chat log.'

        value 'PROMPT', value: ::Ai::DuoWorkflows::MessageKind::PROMPT,
          description: 'Prompt the user sent, including the goal a flow was started with.'
        value 'RESPONSE', value: ::Ai::DuoWorkflows::MessageKind::RESPONSE,
          description: 'Response from the agent, including requests for approval and clarification questions.'
        value 'STEP', value: ::Ai::DuoWorkflows::MessageKind::STEP,
          description: 'Intermediate step: a delegation to a subagent or a system message.'
        value 'TOOL', value: ::Ai::DuoWorkflows::MessageKind::TOOL,
          description: 'Tool call.'
        value 'UNKNOWN', value: ::Ai::DuoWorkflows::MessageKind::UNKNOWN,
          description: 'Message type the classifier does not recognize yet.'
      end
    end
  end
end
