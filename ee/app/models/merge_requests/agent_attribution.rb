# frozen_string_literal: true

module MergeRequests
  # The personal agent that opened a merge request. The merge request's author is the agent's owner,
  # so this is the only record that an agent opened it.
  class AgentAttribution < ApplicationRecord
    self.table_name = 'merge_request_agent_attributions'

    belongs_to :merge_request
    belongs_to :project
    belongs_to :agent, class_name: 'User', foreign_key: :agent_user_id, inverse_of: false

    # @note Keeps the first agent recorded for a merge request and skips any later one without raising,
    #   so it is safe to call inside the caller's transaction.
    # @param merge_request [MergeRequest]
    # @param agent [User] the personal agent that opened the merge request
    # @return [void]
    def self.record(merge_request:, agent:)
      insert_all(
        [{
          merge_request_id: merge_request.id,
          project_id: merge_request.target_project_id,
          agent_user_id: agent.id,
          created_at: Time.current
        }],
        unique_by: :merge_request_id
      )

      nil
    end
  end
end
