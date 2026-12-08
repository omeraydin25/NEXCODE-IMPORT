# frozen_string_literal: true

module Ai
  module FlowTriggers
    module FixLoop
      # Starts a Duo Developer fix run for the failed head pipeline of a merge request that the reviewer approved, and
      # tells the author why the run starts. The run counts as a fix run of the loop, so its end is checked.
      class PipelineFixRunService
        include ::Gitlab::ExclusiveLeaseHelpers

        # `reviewer` is the user of the approval event. Without it, the reviewer comes from the configuration.
        def initialize(merge_request, pipeline:, reviewer: nil)
          @merge_request = merge_request
          @pipeline = pipeline
          @reviewer = reviewer
        end

        # @raise [LeaseTakenError] when another job of the merge request can start a fix run
        # @note Without a flow trigger for the action, the job takes no lease, so it does not delay a fix run for a
        #   request for changes.
        def execute
          unless FixLoop.flow_trigger_for(merge_request, action: PIPELINE_FAILED_ACTION)
            return ServiceResponse.error(message: 'No flow trigger runs on a failed pipeline.',
              reason: :no_flow_trigger)
          end

          in_lock(FixLoop.lease_key(merge_request), ttl: LEASE_TTL, retries: 0) { check_and_start }
        rescue FailedToObtainLockError
          raise LeaseTakenError, "Another job holds the lease for merge request #{merge_request.id}."
        end

        private

        attr_reader :merge_request, :pipeline, :reviewer

        def check_and_start
          result = PipelineFixRunCheck.new(merge_request, pipeline: pipeline, reviewer: reviewer).execute
          payload = result.payload
          if result.reason == :max_fix_runs
            add_note(payload[:trigger], :pipeline_max_fix_runs,
              reviewer: payload[:reviewer], pipeline: pipeline, max_fix_runs: payload[:config].max_fix_runs)
          end

          return result if result.error?

          trigger = payload[:trigger]
          response = start_fix_run(trigger, payload[:reviewer], payload[:parent_workflow])

          if response.success?
            add_note(trigger, :pipeline_fix_run_started, reviewer: payload[:reviewer], pipeline: pipeline)
          else
            add_note(trigger, :fix_run_not_started)
          end

          response
        end

        def start_fix_run(trigger, approver, parent_workflow)
          ::Ai::FlowTriggers::RunService.new(
            project: merge_request.target_project,
            flow_trigger: trigger,
            current_user: approver,
            resource: merge_request,
            parent_workflow: parent_workflow,
            billing_subject: :service_account
          ).execute(
            input: merge_request.iid.to_s,
            event: :merge_request,
            action: PIPELINE_FAILED_ACTION,
            reviewer_username: approver.username,
            reviewer_approved: true,
            pipeline_url: ::Gitlab::UrlBuilder.build(pipeline)
          )
        rescue StandardError => error
          # A run that raises did not start either, so the loop stops as for a run that returns an error.
          ::Gitlab::ErrorTracking.track_exception(error,
            flow_trigger_id: trigger.id, merge_request_id: merge_request.id)
          ServiceResponse.error(message: 'Flow trigger run raised an error.')
        end

        def add_note(trigger, reason, **details)
          FixLoop.add_inherited_service_account(trigger, merge_request.target_project)

          StopService.new(merge_request, service_account: trigger.service_account, reason: reason, details: details)
            .execute
        end
      end
    end
  end
end
