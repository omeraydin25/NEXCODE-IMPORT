# frozen_string_literal: true

module Vulnerabilities
  module NamespaceHistoricalStatistics
    class UpdateTraversalIdsWorker
      include ApplicationWorker

      idempotent!
      deduplicate :until_executing, including_scheduled: true
      data_consistency :sticky

      feature_category :vulnerability_management
      concurrency_limit -> { 25 }
      defer_on_database_health_signal :gitlab_sec, [:vulnerability_namespace_historical_statistics], 1.minute

      def perform(group_id)
        group = Group.find_by_id(group_id)

        return unless group

        Vulnerabilities::NamespaceHistoricalStatistics::UpdateTraversalIdsService.execute(group)
      end
    end
  end
end
