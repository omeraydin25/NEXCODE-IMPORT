# frozen_string_literal: true

module Types
  module Workforce
    class LastSyncStatusEnum < BaseEnum
      graphql_name 'WorkforceLastSyncStatus'
      description 'Result of the latest workforce hierarchy sync.'

      DESCRIPTIONS = {
        never_run: 'No sync has finished yet.',
        success: 'Latest sync succeeded.',
        failed: 'Latest sync failed.'
      }.freeze

      ::Workforce::Hierarchy.last_sync_statuses.each_key do |status|
        value status.upcase, value: status, description: DESCRIPTIONS.fetch(status.to_sym)
      end
    end
  end
end
