# frozen_string_literal: true

module Analytics
  module CycleAnalytics
    # Keeps one aggregation from using a whole cron run when `vsa_per_aggregation_runtime_budget` is on, and lets
    # ops shrink the cron limits during an incident with the `vsa_reduced_cron_limits` flag.
    module RuntimeBudget
      PER_AGGREGATION_RUNTIME = 60.seconds
      REDUCED_DIVISOR = 4

      private

      def max_runtime
        reduced_limits? ? self.class::MAX_RUNTIME / REDUCED_DIVISOR : self.class::MAX_RUNTIME
      end

      def aggregation_runtime_limiter(runtime_limiter)
        return runtime_limiter unless per_aggregation_budget?

        budget = reduced_limits? ? PER_AGGREGATION_RUNTIME / REDUCED_DIVISOR : PER_AGGREGATION_RUNTIME
        remaining = runtime_limiter.max_runtime - runtime_limiter.elapsed_time

        Gitlab::Metrics::RuntimeLimiter.new([budget, remaining].min)
      end

      def per_aggregation_budget?
        Feature.enabled?(:vsa_per_aggregation_runtime_budget, :instance, type: :gitlab_com_derisk)
      end

      def reduced_limits?
        Feature.enabled?(:vsa_reduced_cron_limits, :instance, type: :ops)
      end
    end
  end
end
