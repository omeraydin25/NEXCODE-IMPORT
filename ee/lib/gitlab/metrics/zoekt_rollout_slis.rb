# frozen_string_literal: true

module Gitlab
  module Metrics
    module ZoektRolloutSlis
      include Gitlab::Metrics::SliConfig

      sidekiq_enabled!

      # Dense below 5 minutes, where replicas land when planning has no backlog.
      TIME_TO_READY_BUCKETS = [60, 120, 180, 240, 300, 600, 1_800, 3_600, 7_200, 14_400, 43_200, 86_400].freeze

      class << self
        # A namespace that fails is not retried until zoekt_rollout_retry_interval passes, so failures are rare.
        # Pre-creating the series at zero lets increase() see the first one instead of a new series starting at 1.
        #
        # @return [void]
        def initialize_slis!
          planning_failures_counter.increment({}, 0)
          no_available_nodes_counter.increment({}, 0)
          nil
        end

        # @return [void]
        def increment_planning_failure
          planning_failures_counter.increment({}, 1)
          nil
        end

        # @return [void]
        def increment_no_available_nodes
          no_available_nodes_counter.increment({}, 1)
          nil
        end

        # @param seconds [Float] time from namespace enablement to its replica first becoming ready
        # @return [void]
        def observe_time_to_ready(seconds)
          time_to_ready_histogram.observe({}, seconds)
          nil
        end

        private

        def planning_failures_counter
          Gitlab::Metrics.counter(
            :search_zoekt_rollout_planning_failures_total,
            'Total number of namespaces that Zoekt rollout could not plan a replica for because of missing capacity'
          )
        end

        def no_available_nodes_counter
          Gitlab::Metrics.counter(
            :search_zoekt_rollout_no_available_nodes_total,
            'Total number of Zoekt rollout runs that found no available node while namespaces needed replica changes'
          )
        end

        # @return [Prometheus::Client::Histogram]
        def time_to_ready_histogram
          Gitlab::Metrics.histogram(
            :search_zoekt_replica_time_to_ready_seconds,
            'Seconds from namespace enablement to its Zoekt replica first becoming ready',
            {},
            TIME_TO_READY_BUCKETS
          )
        end
      end
    end
  end
end
