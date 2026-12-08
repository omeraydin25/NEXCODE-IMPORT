# frozen_string_literal: true

module Ai
  module FlowTriggers
    module FixLoop
      # Decides whether a failed head pipeline starts a Duo Developer fix run after the reviewer approved the head
      # commit. After an approval, no request for changes starts the next fix run, so no agent sees that pipeline.
      class PipelineFixRunCheck < BaseCheck
        # No fix run applies to the pipeline, so an approval still gets the note that the merge request is ready.
        READY_NOTE_REASONS = %i[
          not_failed_head_pipeline fix_run_before_approval no_flow_trigger no_review_session
        ].freeze

        # Without `reviewer`, the check takes the reviewer of the configuration from its approval.
        def initialize(merge_request, pipeline:, reviewer: nil)
          super(merge_request)
          @pipeline = pipeline
          @reviewer = reviewer
        end

        def execute
          gate_error = merge_request_error || (reviewer && reviewer_error(reviewer)) || config_error
          return gate_error if gate_error

          # A child pipeline, or the pipeline of an earlier push, is not the head pipeline.
          unless pipeline.failed? && merge_request.diff_head_pipeline == pipeline
            return error_response('Pipeline is not the failed head pipeline.', :not_failed_head_pipeline)
          end

          approval = approval_of_last_push
          return error_response('Reviewer does not approve the last push.', :not_approved) unless approval

          fix_run_error = fix_run_after_push_error(approval)
          return fix_run_error if fix_run_error

          trigger = FixLoop.flow_trigger_for(merge_request, action: PIPELINE_FAILED_ACTION)
          return error_response('No flow trigger runs on a failed pipeline.', :no_flow_trigger) unless trigger

          actor = actor_response(approval)
          return actor if actor.error?

          fix_run_count = fix_runs.created_after(count_start(approval)).count
          if fix_run_count >= config.max_fix_runs
            return error_response('Fix loop reached max_fix_runs.', :max_fix_runs,
              config: config, trigger: trigger, reviewer: approval.user)
          end

          ServiceResponse.success(payload: {
            trigger: trigger, parent_workflow: actor.payload[:parent_workflow], reviewer: approval.user
          })
        end

        private

        attr_reader :pipeline, :reviewer

        def approval_of_last_push
          on_primary do
            push_at = last_push_at
            approval = reviewer_approval
            approval if push_at && approval && approval.created_at > push_at
          end
        end

        # A fix run that started after the approval answers this pipeline, for example when a job fails again after a
        # retry. A fix run that started before the approval belongs to the loop that the approval ends.
        def fix_run_after_push_error(approval)
          last_run_at = on_primary { fix_runs.created_after(last_push_at).maximum(:created_at) }
          return unless last_run_at

          if last_run_at >= approval.created_at
            return error_response('A fix run started after the approval.', :fix_run_after_approval)
          end

          error_response('A fix run started before the approval.', :fix_run_before_approval)
        end

        def actor_response(approval)
          unless fix_run_actor?(approval.user)
            message =
              approval.user.duo_code_review_bot? ? 'Flows cannot start other flows.' : 'Reviewer is not a human.'
            return error_response(message, :no_flow_trigger)
          end

          return ServiceResponse.success unless approval.user.duo_code_review_bot?

          review_session = review_session_before(approval)
          unless review_session
            return error_response('No review session started before the approval.', :no_review_session)
          end

          ServiceResponse.success(payload: { parent_workflow: review_session })
        end

        # The approval event names no review session. The session that approved is the last one before the approval.
        def review_session_before(approval)
          ::Ai::DuoWorkflows::Workflow
            .for_project(merge_request.target_project)
            .for_merge_request(merge_request)
            .code_reviews
            .created_before(approval.created_at)
            .ordered_by_id_desc
            .first
        end

        # Each approval starts a new loop, and a fix run for a pipeline always comes after an approval. So the count
        # starts at the first approval after a human marked the merge request as ready. The note of an approval can come
        # after the fix run that the approval started, so the count starts at the last push before that note.
        def count_start(approval)
          ready_at = last_ready_at
          approvals_after_ready = reviewer_approval_note_times.select { |time| ready_at.nil? || time > ready_at }
          first_approval_at = [*approvals_after_ready, approval.created_at].min

          [last_push_before(first_approval_at) || first_approval_at, ready_at].compact.max
        end

        def last_push_before(time)
          merge_request.merge_request_diffs.recent.filter_map { |diff| diff.created_at if diff.created_at < time }.max
        end
      end
    end
  end
end
