# frozen_string_literal: true

module Types
  module WorkItems
    module Widgets
      class AiSessionBuildStateEnum < Types::BaseEnum
        graphql_name 'WorkItemAiSessionBuildState'
        description 'Build state of a work item, derived from its Developer flow sessions and their merge requests.'

        value 'DEVELOPING', value: :developing,
          description: 'Indicates a session is implementing the work item.'
        value 'AWAITING_INPUT', value: :awaiting_input,
          description: 'Indicates a session is waiting for user input.'
        value 'UPDATING', value: :updating,
          description: 'Indicates an update implementation session is running, ' \
            'or a session is updating an open merge request it started from.'
        value 'FAILED', value: :failed,
          description: 'Indicates the latest session failed.'
        value 'CANCELED', value: :canceled,
          description: 'Indicates the latest session was stopped, ' \
            'or every merge request the sessions created was closed.'
        value 'NEEDS_ATTENTION', value: :needs_attention,
          description: 'Indicates the sessions finished without creating a merge request.'
        value 'READY_FOR_REVIEW', value: :ready_for_review,
          description: 'Indicates an open merge request the sessions created has no reviewers.'
        value 'IN_REVIEW', value: :in_review,
          description: 'Indicates every open merge request the sessions created has reviewers.'
        value 'MERGED', value: :merged,
          description: 'Indicates every merge request the sessions created that was not closed is merged.'
      end
    end
  end
end
