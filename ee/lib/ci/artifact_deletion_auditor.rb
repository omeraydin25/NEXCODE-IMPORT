# frozen_string_literal: true

module Ci
  # Records a `job_artifact_deleted` audit event for each job artifact that a
  # user deletes through the UI or API. Artifacts removed by expiry or by
  # deleting a pipeline or project are not audited, because those deletions
  # are not made by a user.
  class ArtifactDeletionAuditor
    NAME = 'job_artifact_deleted'
    NEVER = 'never'

    def initialize(artifacts:, current_user:)
      @artifacts = Array(artifacts)
      @current_user = current_user
    end

    def execute
      return if artifacts.empty? || current_user.nil?

      preload_jobs

      # The block form queues one event per artifact and writes them together
      # in a single insert.
      ::Gitlab::Audit::Auditor.audit(audit_context) do
        artifacts.each { |artifact| ::Gitlab::Audit::EventQueue.push(event_for(artifact)) }
      end
    end

    private

    attr_reader :artifacts, :current_user

    def audit_context
      {
        name: NAME,
        author: current_user,
        scope: artifacts.first.project,
        target: ::Gitlab::Audit::NullTarget.new,
        message: 'Deleted job artifacts'
      }
    end

    # @note Builds the event model, not a hash: the Auditor adds composite
    #   identity (human_author_*) only to built events, and a hash's
    #   additional_details would overwrite it. Every artifact has a job.
    def event_for(artifact)
      job = artifact.job

      ::AuditEvents::BuildService.new(
        author: current_user,
        scope: artifact.project,
        target: job,
        target_details: job.name,
        message: "Deleted job artifact #{artifact.file_type} (#{artifact.filename}) " \
          "from job #{job.name} (##{artifact.job_id})",
        additional_details: {
          event_name: NAME,
          artifact_id: artifact.id,
          artifact_type: artifact.file_type,
          filename: artifact.filename,
          size: artifact.size,
          expire_at: artifact.expire_at&.iso8601 || NEVER,
          job_id: artifact.job_id,
          job_name: job.name,
          Labkit::Fields::GL_PIPELINE_ID.to_sym => job.pipeline_id
        }
      ).execute
    end

    # @note Loads all jobs in one query, so a bulk deletion of up to 100
    #   artifacts doesn't query once per job.
    def preload_jobs
      ActiveRecord::Associations::Preloader.new(records: artifacts, associations: :job).call
    end
  end
end
