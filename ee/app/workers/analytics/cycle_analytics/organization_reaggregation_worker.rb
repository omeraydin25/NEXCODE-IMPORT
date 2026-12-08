# frozen_string_literal: true

module Analytics
  module CycleAnalytics
    # No-op: ReaggregationWorker runs each aggregation in its organization's context now. This class shipped
    # in 19.6, and a 19.7 migration removes its queued jobs. Delete it in
    # https://gitlab.com/gitlab-org/gitlab/-/work_items/640023.
    class OrganizationReaggregationWorker
      include ApplicationWorker

      idempotent!
      data_consistency :sticky
      feature_category :value_stream_management
      sidekiq_options retry: false

      def perform(*); end
    end
  end
end
