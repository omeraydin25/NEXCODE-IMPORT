# frozen_string_literal: true

module Ai
  module FlowTriggers
    module FixLoop
      # The gates and the fix runs of a fix loop, for the check of a new fix run and for the end checks.
      # Each gate returns an error response, or nil when it passes.
      class BaseCheck
        include ::Gitlab::Utils::StrongMemoize

        def initialize(merge_request)
          @merge_request = merge_request
        end

        private

        attr_reader :merge_request

        # The filter of the flow trigger holds the scope of the loop. The draft gate is the stop signal: a stopped loop
        # marks the merge request as a draft, and it stays stopped until a person marks it as ready.
        def merge_request_error
          return error_response('Merge request is not open.', :not_open) unless merge_request.opened?

          error_response('Merge request is a draft.', :draft) if merge_request.draft?
        end

        def reviewer_error(reviewer)
          return unless config.other_reviewer?(reviewer)

          error_response('Reviewer is not the reviewer of the review configuration.', :other_reviewer)
        end

        # The last gate. A key with an error has no value, so its gate does not apply. A verdict that a valid
        # configuration would skip does not tell the author about the errors.
        def config_error
          error_response('Review configuration is not valid.', :invalid_config, config:) unless config.valid?
        end

        def config
          Config.for_project(merge_request.target_project)
        end
        strong_memoize_attr :config

        def fix_runs
          ::Ai::DuoWorkflows::Workflow
            .for_project(merge_request.target_project)
            .for_merge_request(merge_request)
            .with_workflow_definition(FixLoop.developer_reference)
            .trigger_event_merge_request
        end

        # With `before`, the fix runs of the loop at that time.
        def fix_runs_in_loop(before: nil)
          runs = before ? fix_runs.created_before(before) : fix_runs
          start = loop_start(before: before)
          start ? runs.created_after(start) : runs
        end

        # A loop ends when a human marks the merge request as ready, which a stopped loop needs, or when the reviewer
        # approves.
        def loop_start(before:)
          [last_ready_at(before: before), reviewer_approval_note_times(before: before).max].compact.max
        end

        # A flow that marks the merge request as ready does not end the loop, so a fix run cannot reset its own count.
        def last_ready_at(before: nil)
          system_notes(::SystemNotes::MergeRequestsService::READY_NOTE)
            .filter_map { |note| note.created_at if note.author.human? && before_limit?(note, before: before) }.max
        end

        # The reviewer is the reviewer of the configuration, because the end of a fix run has no verdict.
        def reviewer_approval_note_times(before: nil)
          system_notes(::SystemNotes::MergeRequestsService::APPROVED_NOTE).filter_map do |note|
            note.created_at if !config.other_reviewer?(note.author) && before_limit?(note, before: before)
          end
        end

        def system_notes(text)
          merge_request.notes.system.for_note_or_capitalized_note(text).inc_author
        end

        def before_limit?(note, before:)
          before.nil? || note.created_at < before
        end

        # The approval of the reviewer of the configuration, or nil. Each Duo Code Review session removes the approval
        # of the bot when it starts, so an approval of the bot is always for the commit of its review.
        def reviewer_approval
          merge_request.approvals.find { |approval| !config.other_reviewer?(approval.user) }
        end

        # RefreshService adds a diff for each push.
        def last_push_at
          merge_request.merge_request_diffs.maximum(:created_at)
        end

        def chaining_enabled?
          Feature.enabled?(:ai_flow_trigger_chaining, merge_request.target_project.root_ancestor)
        end

        # As for a request for changes, a fix run for the Duo Code Review bot is a child of a review session, and a
        # fix run for a human reviewer acts for that reviewer. A run cannot act for another account without a session.
        def fix_run_actor?(reviewer)
          reviewer.duo_code_review_bot? ? chaining_enabled? : reviewer.human?
        end

        # The jobs hold a lease for each merge request, and the primary has the run of the last job and the newest
        # diff.
        def on_primary(&block)
          ::Gitlab::Database::LoadBalancing::SessionMap.current(::Ai::DuoWorkflows::Workflow.load_balancer)
            .use_primary(&block)
        end

        def error_response(message, reason, **payload)
          ServiceResponse.error(message: message, reason: reason, payload: payload)
        end
      end
    end
  end
end
