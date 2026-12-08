# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::NotifyReviewPublishedService, feature_category: :code_review_workflow do
  let_it_be(:merge_request) { create(:merge_request) }
  let_it_be(:user) { merge_request.author }
  let_it_be(:review) { create(:review, merge_request: merge_request, author: user) }

  let(:service) { described_class.new(project: merge_request.project, current_user: user) }

  def execute(**kwargs)
    service.execute(merge_request, **kwargs)
  end

  it 'publishes the review with its summary note and decision' do
    expect { execute(review_id: review.id, summary_note_id: 1, reviewer_state: 'approved') }
      .to publish_event(MergeRequests::DraftNotePublishedEvent).with(
        current_user_id: user.id, merge_request_id: merge_request.id,
        review_id: review.id, summary_note_id: 1, reviewer_state: 'approved'
      )
  end

  it 'leaves out a summary note without a review and a state that is not a review decision' do
    expect { execute(summary_note_id: 1, reviewer_state: 'unapproved') }
      .to publish_event(MergeRequests::DraftNotePublishedEvent).with(
        current_user_id: user.id, merge_request_id: merge_request.id
      )
  end

  it 'checks whether the review resolved every thread' do
    expect_next_instance_of(MergeRequests::ResolvedDiscussionNotificationService) do |resolved_service|
      expect(resolved_service).to receive(:execute).with(merge_request, send_notifications: false)
    end

    execute(review_id: review.id)
  end
end
