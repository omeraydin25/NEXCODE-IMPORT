# frozen_string_literal: true

module Ai
  module RiskAssessment
    # No-op: nothing queues this job any more. Remove in a later release.
    class CalculateScoreWorker
      include ApplicationWorker

      data_consistency :delayed
      idempotent!
      defer_on_database_health_signal :gitlab_main, [:merge_requests_risk_assessments]
      feature_category :dap_code_review
      urgency :low

      sidekiq_options retry: 3

      def perform(*); end
    end
  end
end
