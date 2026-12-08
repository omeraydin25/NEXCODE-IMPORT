# frozen_string_literal: true

module Gitlab
  module Metrics
    # Reuses the SLI boot hook only to pre-create the counter series at zero. The counter is a plain
    # metric (not gitlab_sli_*), so it is outside the error-budget machinery.
    module GroupActivitySlis
      include Gitlab::Metrics::SliConfig

      puma_enabled!

      COUNT_TYPES = %w[issues merge_requests new_members].freeze
      SOURCES = %w[timeout cache].freeze

      class << self
        # @note Timeouts are spread over many pods, so most pods see one or none between restarts.
        #   Pre-creating the series at zero lets increase() see the first one instead of a new series starting at 1.
        # @return [void]
        def initialize_slis!
          COUNT_TYPES.product(SOURCES).each do |count_type, source|
            too_large_counter.increment({ count_type: count_type, source: source }, 0)
          end

          nil
        end

        # @note A label value missing from COUNT_TYPES or SOURCES has no zero series, so its first event
        #   would be lost to increase() again. That raises in development and test, and is only logged in production.
        # @param count_type [Symbol, String] one of COUNT_TYPES
        # @param source [Symbol, String] one of SOURCES
        # @return [void]
        def increment_too_large(count_type:, source:)
          labels = { count_type: count_type.to_s, source: source.to_s }

          unless COUNT_TYPES.include?(labels[:count_type]) && SOURCES.include?(labels[:source])
            Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
              ArgumentError.new("Group activity labels without a zero series: #{labels}")
            )
          end

          too_large_counter.increment(labels, 1)
          nil
        end

        private

        # @return [Prometheus::Client::Counter]
        def too_large_counter
          Gitlab::Metrics.counter(
            :gitlab_group_activity_count_too_large_total,
            'Group activity counts returned as too large instead of a number'
          )
        end
      end
    end
  end
end
