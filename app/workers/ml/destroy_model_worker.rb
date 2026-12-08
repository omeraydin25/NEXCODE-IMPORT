# frozen_string_literal: true

module Ml
  class DestroyModelWorker
    include ApplicationWorker
    include CronjobChildWorker
    include LimitedCapacity::Worker

    data_consistency :sticky
    feature_category :mlops
    urgency :low
    idempotent!
    defer_on_database_health_signal :gitlab_main_org,
      %i[ml_candidates ml_model_version_metadata ml_model_versions packages_package_files packages_packages],
      1.minute

    MAX_CAPACITY = 2
    MAX_WRITTEN_ROWS = 25_000
    # The same marking budget as Ml::DestroyExperimentWorker: a marked file writes more WAL than a deleted row.
    MAX_MARKED_ROWS = 5_000
    MAX_RUNTIME = 2.minutes
    # Longer than a slice, so another job picks the model up only if this one died.
    CLAIM_TIMEOUT = 10.minutes

    def perform_work
      model = claim_next_model
      return unless model

      service = Ml::DeleteMarkedModelService.new(model,
        max_rows: MAX_WRITTEN_ROWS, max_marked_rows: MAX_MARKED_ROWS,
        runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new(MAX_RUNTIME))
      completed = service.execute.payload[:completed]

      model.update_column(:deleted_on, Time.current) unless completed

      log_extra_metadata_on_done(:model_id, model.id)
      log_extra_metadata_on_done(:project_id, model.project_id)
      log_extra_metadata_on_done(:written_rows, service.written_rows)
      log_extra_metadata_on_done(:marked_rows, service.marked_rows)
      log_extra_metadata_on_done(:completed, completed)
    rescue StandardError => exception
      # The claim stays, so the model is retried after CLAIM_TIMEOUT.
      Gitlab::ErrorTracking.log_exception(exception, class: self.class.name, model_id: model&.id,
        Labkit::Fields::GL_PROJECT_ID => model&.project_id, written_rows: service&.written_rows,
        marked_rows: service&.marked_rows)
    end

    def remaining_work_count
      Ml::Model.ready_for_deletion.limit(max_running_jobs + 1).count
    end

    def max_running_jobs
      MAX_CAPACITY
    end

    private

    def claim_next_model
      Ml::Model.transaction do
        Ml::Model.next_ready_for_deletion&.tap do |model|
          model.update_column(:deleted_on, CLAIM_TIMEOUT.from_now)
        end
      end
    end
  end
end
