# frozen_string_literal: true

module GitlabSubscriptions
  module Trials
    class ScheduleUsageCaptureWorker
      include ApplicationWorker
      include CronjobQueue

      data_consistency :sticky
      feature_category :acquisition
      idempotent!

      BATCH_SIZE = 100
      # Trial length is decided by CustomersDot (30 or 60 days), so "day 30" cannot be the trigger.
      # Every run inside the window refreshes the snapshot: the last day's numbers win and a failed
      # CustomersDot read gets a second try before trial credits stop being readable.
      CAPTURE_WINDOW_DAYS = 2
      # CustomersDot rate-limits requests per client IP, so the night's reads go out one slice per
      # interval, counted across batches and days. Sizing: https://gitlab.com/gitlab-org/gitlab/-/work_items/637837
      SLICE_SIZE = 10
      SLICE_INTERVAL = 10.seconds

      def perform
        return unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

        scheduled_count = 0
        slice_count = 0

        # One loop per day keeps every batch and boundary query on the (trial_ends_on, id) index.
        (1..CAPTURE_WINDOW_DAYS).each do |days_ahead|
          GitlabSubscription
            .with_ultimate_trial_ending_on(Date.current + days_ahead)
            .each_batch(of: BATCH_SIZE) do |batch|
              batch.preload_namespace_with_route.to_a.each_slice(SLICE_SIZE) do |subscriptions|
                # bulk_perform_in rejects a delay of zero, so the first slice already waits one interval.
                slice_count += 1
                schedule(subscriptions, delay: slice_count * SLICE_INTERVAL)

                scheduled_count += subscriptions.size
              end
            end
        end

        log_extra_metadata_on_done(:scheduled_count, scheduled_count)
      end

      private

      def schedule(subscriptions, delay:)
        CaptureUsageWorker.bulk_perform_in_with_contexts(
          delay,
          subscriptions,
          arguments_proc: ->(subscription) { subscription.id },
          context_proc: ->(subscription) { { namespace: subscription.namespace } }
        )
      end
    end
  end
end
