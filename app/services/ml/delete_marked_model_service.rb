# frozen_string_literal: true

module Ml
  # Deletes the versions of a model marked for deletion in batches and marks their packages for destruction, then
  # hands its default experiment to Ml::DestroyExperimentWorker and deletes the model. It stops at max_rows,
  # max_marked_rows or the runtime limit, and the result tells if versions remain.
  class DeleteMarkedModelService
    include Ml::PackageDestructionMarking

    BATCH_PAUSE = 0.01
    # A package update writes every index of packages_packages, so the batches stay as small as the run batches.
    BATCH_SIZE = 20

    attr_reader :written_rows, :marked_rows

    def initialize(model, max_rows:, max_marked_rows:, runtime_limiter:)
      @model = model
      @max_rows = max_rows
      @max_marked_rows = max_marked_rows
      @runtime_limiter = runtime_limiter
      @written_rows = 0
      @marked_rows = 0
    end

    def execute
      completed = delete_versions && destroy_model

      ServiceResponse.success(payload: { completed: completed })
    end

    private

    attr_reader :model, :max_rows, :max_marked_rows, :runtime_limiter

    def delete_versions
      loop do
        return false if limit_reached?

        package_ids = delete_version_batch
        return true if package_ids.nil?

        @marked_rows += mark_package_slice(package_ids) if package_ids.any?
        sleep(BATCH_PAUSE)
      end
    end

    # @note Locks the versions before their runs, as a version delete does. The runs are unlinked to keep them out
    #   of the ml_candidates cascade; Ml::DestroyExperimentWorker deletes them with the default experiment.
    def delete_version_batch
      Ml::ModelVersion.transaction do
        rows = model.versions.lock_ids_and_package_ids(BATCH_SIZE)
        next if rows.empty?

        version_ids = rows.map(&:first)
        @written_rows += Ml::Candidate.for_model_version_ids(version_ids).update_all(model_version_id: nil)
        @written_rows += Ml::ModelVersionMetadata.for_model_version_ids(version_ids).delete_all
        @written_rows += Ml::ModelVersion.id_in(version_ids).delete_all

        rows.filter_map(&:last).tap { |package_ids| @marked_rows += mark_packages(package_ids) }
      end
    end

    def destroy_model
      Ml::Model.transaction do
        model.lock!
        next false if model.versions.exists?

        model.default_experiment&.update!(model_id: nil, deleted_on: Time.current)
        model.destroy!
        true
      end
    end

    def limit_reached?
      written_rows + marked_rows >= max_rows || marked_rows >= max_marked_rows || runtime_limiter.over_time?
    end
  end
end

Ml::DeleteMarkedModelService.prepend_mod
