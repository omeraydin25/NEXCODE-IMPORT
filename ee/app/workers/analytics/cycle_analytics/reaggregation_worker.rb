# frozen_string_literal: true

module Analytics
  module CycleAnalytics
    class ReaggregationWorker
      include ApplicationWorker
      include LoopWithRuntimeLimit
      include Analytics::CycleAnalytics::RuntimeBudget
      include CronjobQueue

      MAX_RUNTIME = 270.seconds

      idempotent!

      data_consistency :always
      feature_category :value_stream_management

      def perform
        current_time = Time.current

        loop_with_runtime_limit(max_runtime) do |runtime_limiter|
          batch = Analytics::CycleAnalytics::Aggregation
            .load_batch(current_time, :last_full_run_at)
            .with_namespace_organization
          break if batch.empty?

          batch.each do |aggregation|
            with_context(organization: aggregation.namespace.organization) do
              Analytics::CycleAnalytics::NamespaceAggregatorService.new(aggregation: aggregation, mode: :full,
                runtime_limiter: aggregation_runtime_limiter(runtime_limiter)).execute
            end

            break if runtime_limiter.over_time?
          end
        end
      end
    end
  end
end
