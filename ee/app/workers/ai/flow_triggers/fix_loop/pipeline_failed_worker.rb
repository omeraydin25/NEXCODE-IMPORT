# frozen_string_literal: true

module Ai
  module FlowTriggers
    module FixLoop
      # Starts a Duo Developer fix run when the head pipeline of a merge request fails after the reviewer approved the
      # head commit. When the pipeline fails before the approval, the approval starts the run.
      #
      # rubocop:disable Sidekiq/EnforceDatabaseHealthSignalDeferral -- the author waits for the fix run, and the job does little database work
      class PipelineFailedWorker
        include ApplicationWorker

        feature_category :dap_triggers
        data_consistency :sticky
        urgency :low
        idempotent!

        concurrency_limit -> { 100 }

        # The job writes as the service account of the trigger. The pipeline hooks job of a push by a session would
        # otherwise give the job the composite identity of that session.
        skip_composite_identity_passthrough!

        # nil falls through to Sidekiq's own exponential backoff.
        sidekiq_retry_in do |_count, exception|
          LEASE_TTL.to_i if exception.is_a?(LeaseTakenError)
        end

        # @note The pipeline hooks job calls this for each status of each pipeline. A project without a flow trigger
        #   on merge request events queues no job, so a failed pipeline costs one query. No job is queued while the
        #   flag is off, so a Sidekiq node without this worker gets none during the first deploy.
        def self.queue_for(pipeline)
          return unless pipeline.failed?
          # The head pipeline of a merge request has one of these sources, so a child pipeline queues no job.
          return unless ::Enums::Ci::Pipeline.ci_sources.key?(pipeline.source.to_sym)
          return unless ::Ai::FlowTrigger.registered_for?(pipeline.project_id, :merge_request)
          return unless feature_enabled?(pipeline.project)

          perform_async(pipeline.id)
        end

        def self.feature_enabled?(project)
          ::Gitlab::Ai::SoftwareFactory.available?(project)
        end

        def perform(pipeline_id)
          pipeline = ::Ci::Pipeline.find_by_id(pipeline_id)
          # A retry of a job can run the pipeline again before this job runs.
          return unless pipeline&.failed?
          return unless self.class.feature_enabled?(pipeline.project)

          # `queue_for` checked the trigger and the flag of this project only. A pipeline in a fork can also belong to
          # a merge request into the upstream project, so `of_projects` skips it. `PipelineFixRunService` skips each
          # merge request whose head pipeline is another one.
          pipeline.all_merge_requests.opened.of_projects(pipeline.project_id).each do |merge_request|
            result = PipelineFixRunService.new(merge_request, pipeline: pipeline).execute
            next if result.success?

            logger.info(structured_payload(message: "Fix loop pipeline fix run not started: #{result.message}",
              reason: result.reason, merge_request_id: merge_request.id, pipeline_id: pipeline.id))
          end
        end
      end
      # rubocop:enable Sidekiq/EnforceDatabaseHealthSignalDeferral
    end
  end
end
