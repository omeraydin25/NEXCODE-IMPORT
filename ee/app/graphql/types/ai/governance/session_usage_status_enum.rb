# frozen_string_literal: true

module Types
  module Ai
    module Governance
      class SessionUsageStatusEnum < BaseEnum
        graphql_name 'AiGovernanceSessionUsageStatus'
        description 'Whether usage is available for an AI governance session.'

        value 'AVAILABLE', value: :available, description: 'Usage is recorded for the session.'
        value 'PENDING', value: :pending,
          description: 'No usage recorded yet. Billing has not finished a sync late enough to include the session.'
        value 'UNAVAILABLE', value: :unavailable,
          description: 'No usage is recorded for the session. `unavailableReason` says why.'
      end
    end
  end
end
