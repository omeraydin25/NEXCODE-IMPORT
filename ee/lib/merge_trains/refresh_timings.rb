# frozen_string_literal: true

module MergeTrains
  # Sums the time a merge train refresh pass spends in each phase, across all of its cars, and keeps
  # the longest time a car waited between being ready to merge and its merge starting.
  # Passed down from MergeTrains::RefreshService.
  class RefreshTimings
    PHASE_LOG_FIELDS = {
      validation: :validation_duration_s,
      train_ref: :train_ref_duration_s,
      pipeline_creation: :pipeline_creation_duration_s,
      merge: :merge_duration_s
    }.freeze

    def initialize
      @totals = PHASE_LOG_FIELDS.keys.index_with(0.0)
      @max_merge_wait = nil
    end

    # @note Records the time even when the block raises, so a phase that fails still counts.
    def instrument(phase)
      raise ArgumentError, "unknown phase: #{phase}" unless @totals.key?(phase)

      start = ::Gitlab::Metrics::System.monotonic_time

      begin
        yield
      ensure
        @totals[phase] += ::Gitlab::Metrics::System.monotonic_time - start
      end
    end

    def observe_merge_wait(seconds)
      @max_merge_wait = [@max_merge_wait, seconds].compact.max
    end

    def to_h
      precision = ::Gitlab::InstrumentationHelper::DURATION_PRECISION
      fields = @totals.to_h { |phase, total| [PHASE_LOG_FIELDS.fetch(phase), total.round(precision)] }
      fields[:max_merge_wait_duration_s] = @max_merge_wait.round(precision) if @max_merge_wait

      fields
    end
  end
end
