# frozen_string_literal: true

module Types
  module Ai
    module Governance
      class SessionUsageUnavailableReasonEnum < BaseEnum
        graphql_name 'AiGovernanceSessionUsageUnavailableReason'
        description 'Why usage is unavailable for an AI governance session.'

        value 'NOT_BILLED', value: :not_billed,
          description: 'Billing recorded no billed credits for the session, ' \
            'for example because its usage was promotional or beta.'
        value 'ANALYTICS_OFF', value: :analytics_off,
          description: 'ClickHouse is not enabled for analytics, so usage cannot be read.'
        value 'NO_RECENT_SYNC', value: :no_recent_sync,
          description: 'No credits sync has finished in the last 90 days for the top-level group, ' \
            'or for the instance on self-managed. The sync only visits groups billed in that time.'
      end
    end
  end
end
