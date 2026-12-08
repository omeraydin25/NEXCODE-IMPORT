# frozen_string_literal: true

module MergeRequests
  # Notifies about a published review: MergeRequests::DraftNotePublishedEvent raises the review to-do
  # items and emails, and the resolved-discussion check covers threads the review resolved.
  class NotifyReviewPublishedService < MergeRequests::BaseService
    # @param merge_request [MergeRequest]
    # @param review_id [Integer, nil]
    # @param summary_note_id [Integer, nil] a persisted summary note of the review
    # @param reviewer_state [String, nil] the decision that took effect, for the review to-do items
    def execute(merge_request, review_id: nil, summary_note_id: nil, reviewer_state: nil)
      publish_event(merge_request, review_id, summary_note_id, reviewer_state)

      MergeRequests::ResolvedDiscussionNotificationService
        .new(project: project, current_user: current_user)
        .execute(merge_request, send_notifications: false)
    end

    private

    def publish_event(merge_request, review_id, summary_note_id, reviewer_state)
      data = { current_user_id: current_user.id, merge_request_id: merge_request.id }
      data[:review_id] = review_id if review_id
      data[:summary_note_id] = summary_note_id if review_id && summary_note_id
      if UpdateReviewerStateService::REVIEWER_ASSIGNMENT_STATES.include?(reviewer_state)
        data[:reviewer_state] = reviewer_state
      end

      Gitlab::EventStore.publish(MergeRequests::DraftNotePublishedEvent.new(data: data))
    end
  end
end
