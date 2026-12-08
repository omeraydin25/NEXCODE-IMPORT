# frozen_string_literal: true

module Ml
  # Deletes the runs of an experiment in batches with Ml::DeleteRunsService.
  # It stops when it reaches max_rows, max_marked_rows or the runtime limit, and the result tells if runs remain.
  class DeleteExperimentRunsService
    BATCH_SIZE = 100

    attr_reader :deleted_rows, :marked_rows

    def initialize(experiment, max_rows:, max_marked_rows:, runtime_limiter:)
      @experiment = experiment
      @max_rows = max_rows
      @max_marked_rows = max_marked_rows
      @runtime_limiter = runtime_limiter
      @deleted_rows = 0
      @marked_rows = 0
    end

    def execute
      ServiceResponse.success(payload: { completed: delete_runs })
    end

    private

    attr_reader :experiment, :max_rows, :max_marked_rows, :runtime_limiter

    def delete_runs
      completed = true

      experiment.candidates.each_batch(of: BATCH_SIZE, column: :eid) do |candidates|
        service = Ml::DeleteRunsService.new(candidates,
          runtime_limiter: runtime_limiter, max_rows: max_rows - deleted_rows - marked_rows,
          max_marked_rows: max_marked_rows - marked_rows)
        completed = service.execute.payload[:completed]
        @deleted_rows += service.deleted_rows
        @marked_rows += service.marked_rows
        break unless completed
      end

      completed
    end
  end
end
