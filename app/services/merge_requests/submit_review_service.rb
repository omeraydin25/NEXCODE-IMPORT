# frozen_string_literal: true

module MergeRequests
  # Publishes a review with the reviewer's decision. Requesting changes can block the merge, so it applies
  # before the notes are published; approving can unblock it, so it waits until the review's threads exist.
  # Notifications go out last, so the review to-do items carry the decision that took effect.
  class SubmitReviewService < MergeRequests::BaseService
    BLOCKING_STATES = %w[requested_changes].freeze

    # @param merge_request [MergeRequest]
    # @param draft [DraftNote, nil] publishes only this draft
    # @option params [String] :reviewer_state approved, reviewed or requested_changes; blank adds no decision
    # @option params [Hash] :approval_params passed to MergeRequests::ApprovalService
    # @option params [Hash] :publish_params passed to DraftNotes::PublishService
    # @option params [Boolean] :clear_requested_changes a reviewed decision also clears the reviewer's requested changes
    # @return [Hash] the DraftNotes::PublishService result, plus :decision from #apply_decision
    def execute(merge_request, draft: nil)
      # A review that publishing refuses must not block the merge.
      rejection = publish_service(merge_request).publish_error(draft: draft) if blocking_decision?
      return rejection.merge(decision: nil) if rejection

      decision = apply_decision(merge_request) if blocking_decision?

      result = publish_service(merge_request).execute(draft: draft)

      # Approving without the review's threads is the failure this order prevents.
      return result.merge(decision: decision) unless result[:status] == :success

      result.merge(decision: decide_and_notify(merge_request, draft, result, decision))
    end

    # @return [Boolean] whether #execute publishes draft notes or a review to notify about
    def publishes_draft_notes?(merge_request, draft: nil)
      publish_service(merge_request).publishes_draft_notes?(draft: draft)
    end

    private

    def publish_service(merge_request)
      @publish_service ||= DraftNotes::PublishService
        .new(merge_request, current_user, publish_params.merge(defer_notifications: true))
    end

    # @note The notes are published by now, so their notifications go out even when the decision raises.
    def decide_and_notify(merge_request, draft, result, blocking_decision)
      decision = blocking_decision
      decision = apply_decision(merge_request) if reviewer_state && !blocking_decision?
      decision
    ensure
      notify(merge_request, result, decision) if notify?(draft, result)
    end

    # @return [Hash] :state the reviewer state that took effect, :message an error or warning for the
    #   reviewer, and :reason the MergeRequests::ApprovalService reason when approving
    def apply_decision(merge_request)
      return approve(merge_request) if reviewer_state == 'approved'

      clear_requested_changes(merge_request) if reviewer_state == 'reviewed' && params[:clear_requested_changes]

      result = MergeRequests::UpdateReviewerStateService
        .new(project: project, current_user: current_user, fall_back_to_reviewed: true)
        .execute(merge_request, reviewer_state)

      { state: result[:state], message: result[:warning] }
    end

    def approve(merge_request)
      approval = MergeRequests::ApprovalService
        .new(project: project, current_user: current_user, params: params[:approval_params] || {})
        .execute(merge_request)

      return { state: 'approved', reason: approval.reason } if approval.success? || approval.reason == :already_approved
      return { state: nil, reason: approval.reason, message: approval.message } if approval.reason != :not_eligible

      # Someone who can't approve still left a review, so it counts as one.
      reviewed = MergeRequests::UpdateReviewerStateService
        .new(project: project, current_user: current_user)
        .execute(merge_request, 'reviewed')

      { state: ('reviewed' if reviewed[:status] == :success), reason: approval.reason, message: approval.message }
    end

    # @note Overridden in EE, where requested changes can block the merge
    def clear_requested_changes(_merge_request); end

    def notify(merge_request, result, decision)
      MergeRequests::NotifyReviewPublishedService.new(project: project, current_user: current_user).execute(
        merge_request,
        review_id: result[:review_id],
        summary_note_id: result[:summary_note_id],
        reviewer_state: decision&.dig(:state)
      )
    end

    # @note Mirrors when DraftNotes::PublishService notifies by itself.
    def notify?(draft, result)
      (draft || result[:review_id]) && !Gitlab::Utils.to_boolean(publish_params[:defer_notifications])
    end

    def blocking_decision?
      BLOCKING_STATES.include?(reviewer_state)
    end

    def reviewer_state
      params[:reviewer_state].presence
    end

    def publish_params
      params[:publish_params] || {}
    end
  end
end

MergeRequests::SubmitReviewService.prepend_mod
