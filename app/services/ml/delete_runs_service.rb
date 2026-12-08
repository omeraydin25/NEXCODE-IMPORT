# frozen_string_literal: true

module Ml
  # Deletes one batch of runs in statements of bounded size: it deletes their latest metrics, metrics, params and
  # metadata, then the runs, and marks the artifact packages of the deleted runs for destruction. The result tells
  # if it stopped on the limits.
  class DeleteRunsService
    include Ml::PackageDestructionMarking

    BATCH_PAUSE = 0.01
    RUN_BATCH_SIZE = 20
    # Metric and metadata rows of a dense run sit about 1 to 2 per heap page, so a cold statement reads a page for
    # every 1 to 2 rows.
    RUN_CHILDREN_SUB_BATCH_SIZES = {
      Ml::CandidateLatestMetric => 10_000,
      Ml::CandidateMetric => 1_000,
      Ml::CandidateParam => 10_000,
      Ml::CandidateMetadata => 1_000
    }.freeze

    attr_reader :deleted_rows, :marked_rows

    def initialize(candidates, runtime_limiter:, max_rows: nil, max_marked_rows: nil)
      # Skips runs that a model version uses. A run promoted during the batch keeps its package but can lose its data.
      @candidates = candidates.without_model_version
      @runtime_limiter = runtime_limiter
      @max_rows = max_rows
      @max_marked_rows = max_marked_rows
      @deleted_rows = 0
      @marked_rows = 0
    end

    def execute
      completed = delete_run_children && delete_runs

      ServiceResponse.success(payload: { completed: completed })
    end

    private

    attr_reader :candidates, :runtime_limiter, :max_rows, :max_marked_rows

    # @note Marks a package only after its run is deleted, so a run that is updated or promoted before the delete
    #   keeps its files. The limits stop it only between slices, because no run is left to resume the marking.
    def delete_runs
      loop do
        return false if marking_limit_reached?

        runs = Ml::Candidate.transaction do
          candidates.lock_ids_and_package_ids(RUN_BATCH_SIZE).tap do |locked_runs|
            next if locked_runs.empty?

            @deleted_rows += Ml::Candidate.id_in(locked_runs.map(&:first)).delete_all
            @marked_rows += mark_packages(locked_runs.filter_map(&:last))
          end
        end
        return true if runs.empty?

        package_ids = runs.filter_map(&:last)
        @marked_rows += mark_package_slice(package_ids) if package_ids.any?
      end
    end

    # @note Deletes latest metrics, metrics, params and metadata before the runs, so no statement cascades through
    #   whole runs.
    def delete_run_children
      RUN_CHILDREN_SUB_BATCH_SIZES.each do |model, sub_batch_size|
        loop do
          return false if limit_reached?

          deleted = model.for_candidates(candidates).limit(sub_batch_size).delete_all
          @deleted_rows += deleted
          sleep(BATCH_PAUSE)

          break if deleted < sub_batch_size
        end
      end

      true
    end

    def marking_limit_reached?
      limit_reached? || (max_marked_rows && marked_rows >= max_marked_rows)
    end

    def limit_reached?
      (max_rows && deleted_rows + marked_rows >= max_rows) || runtime_limiter.over_time?
    end
  end
end
