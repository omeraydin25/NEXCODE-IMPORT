# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::SubmitReviewService, feature_category: :code_review_workflow do
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:reviewer) { create(:user, maintainer_of: project) }

  let(:merge_request) { create(:merge_request, source_project: project, target_project: project) }
  let(:reviewer_state) { nil }
  let(:publish_params) { {} }
  let(:params) { { reviewer_state: reviewer_state, publish_params: publish_params } }
  let(:snapshots) { [] }

  subject(:result) do
    described_class.new(project: project, current_user: reviewer, params: params).execute(merge_request)
  end

  # @param step [Symbol] :note_created or :announced (DraftNotePublishedEvent)
  def snapshot(step)
    record = merge_request.merge_request_reviewers.find_by(user_id: reviewer.id)

    snapshots << { step: step, approved: merge_request.approved_by?(reviewer), reviewer_state: record.state }
  end

  def published_events
    snapshots.select { |s| s[:step] == :announced }
  end

  before do
    create(:merge_request_reviewer, merge_request: merge_request, reviewer: reviewer)
    create(:draft_note, merge_request: merge_request, author: reviewer, note: 'a new thread')

    allow_next_instance_of(Notes::CreateService) do |service|
      allow(service).to receive(:execute).and_wrap_original do |original, *args, **kwargs|
        snapshot(:note_created)
        original.call(*args, **kwargs)
      end
    end

    allow(Gitlab::EventStore).to receive(:publish).and_wrap_original do |original, event|
      if event.is_a?(MergeRequests::DraftNotePublishedEvent)
        snapshot(:announced)
        snapshots.last[:data] = event.data
      end

      original.call(event)
    end
  end

  context 'without a decision' do
    it 'publishes the review and announces it without a reviewer state', :aggregate_failures do
      expect(result).to include(status: :success, decision: nil)
      expect(merge_request.notes.user.count).to eq(1)
      expect(published_events.sole[:data]).not_to have_key(:reviewer_state)
    end
  end

  context 'when approving' do
    let(:reviewer_state) { 'approved' }

    it 'approves once the note exists and announces the approval', :aggregate_failures do
      expect(result).to include(status: :success, decision: { state: 'approved', reason: nil })
      expect(snapshots.pluck(:step, :approved)).to eq([[:note_created, false], [:announced, true]])
      expect(published_events.sole[:data]).to include(reviewer_state: 'approved')
    end

    context 'when the reviewer cannot approve' do
      before do
        allow(merge_request).to receive(:eligible_for_approval_by?).and_return(false)
      end

      it 'submits the review as reviewed', :aggregate_failures do
        expect(result[:decision]).to include(state: 'reviewed', reason: :not_eligible)
        expect(result[:decision][:message]).to be_present
        expect(published_events.sole[:data]).to include(reviewer_state: 'reviewed')
      end

      context 'when the reviewer state cannot be updated' do
        before do
          allow_next_instance_of(MergeRequests::UpdateReviewerStateService) do |service|
            allow(service).to receive(:execute).and_return(status: :error, message: 'Failed to update reviewer')
          end
        end

        it 'announces the review without a reviewer state', :aggregate_failures do
          expect(result[:decision]).to include(state: nil, reason: :not_eligible)
          expect(published_events.sole[:data]).not_to have_key(:reviewer_state)
        end
      end
    end

    context 'when the approval is refused' do
      before do
        allow_next_instance_of(MergeRequests::ApprovalService) do |service|
          allow(service).to receive(:execute).and_return(
            ServiceResponse.error(message: 'Merge request is already merged', reason: :merge_request_merged)
          )
        end
      end

      it 'announces the review without a reviewer state', :aggregate_failures do
        expect(result).to include(
          status: :success,
          decision: { state: nil, reason: :merge_request_merged, message: 'Merge request is already merged' }
        )
        expect(published_events.sole[:data]).not_to have_key(:reviewer_state)
      end
    end

    context 'when the review cannot be published' do
      let(:publish_params) { { review_id: non_existing_record_id } }

      it 'neither approves nor announces', :aggregate_failures do
        expect(result).to include(status: :error, decision: nil)
        expect(merge_request.approved_by?(reviewer)).to be(false)
        expect(published_events).to be_empty
      end
    end

    context 'when approving raises' do
      before do
        allow_next_instance_of(MergeRequests::ApprovalService) do |service|
          allow(service).to receive(:execute).and_raise(StandardError, 'boom')
        end
      end

      it 'still announces the published note, without a reviewer state', :aggregate_failures do
        expect { result }.to raise_error(StandardError, 'boom')
        expect(merge_request.notes.user.count).to eq(1)
        expect(published_events.sole[:data]).not_to have_key(:reviewer_state)
      end
    end

    context 'when the caller defers notifications' do
      let(:publish_params) { { defer_notifications: true } }

      it 'approves without announcing', :aggregate_failures do
        expect(result[:decision]).to include(state: 'approved')
        expect(published_events).to be_empty
      end
    end
  end

  context 'when requesting changes' do
    let(:reviewer_state) { 'requested_changes' }

    it 'requests changes before the note exists and announces the decision', :aggregate_failures do
      expect(result).to include(status: :success, decision: { state: 'requested_changes', message: nil })
      expect(snapshots.pluck(:step, :reviewer_state))
        .to eq([[:note_created, 'requested_changes'], [:announced, 'requested_changes']])
      expect(published_events.sole[:data]).to include(reviewer_state: 'requested_changes')
    end

    context 'when the review cannot be published' do
      let(:publish_params) { { review_id: non_existing_record_id } }

      it 'requests no changes', :aggregate_failures do
        expect(result).to include(status: :error, message: 'Review not found', decision: nil)
        expect(merge_request.find_reviewer(reviewer).state).to eq('unreviewed')
        expect(published_events).to be_empty
      end
    end

    context 'when a draft has a quick action the scope does not permit' do
      let(:publish_params) do
        { scope_validator: instance_double(Gitlab::Auth::ScopeValidator, permit_quick_actions?: false) }
      end

      before do
        create(:draft_note, merge_request: merge_request, author: reviewer, note: "Done\n/close")
      end

      it 'raises before requesting changes', :aggregate_failures do
        expect { result }.to raise_error(QuickActions::InterpretService::QuickActionsNotAllowedError)
        expect(merge_request.find_reviewer(reviewer).state).to eq('unreviewed')
        expect(merge_request.notes.user).to be_empty
      end
    end
  end

  context 'when submitting as reviewed' do
    let(:reviewer_state) { 'reviewed' }

    it 'marks the review as reviewed once the note exists', :aggregate_failures do
      expect(result[:decision]).to eq(state: 'reviewed', message: nil)
      expect(snapshots.pluck(:step, :reviewer_state)).to eq([[:note_created, 'unreviewed'], [:announced, 'reviewed']])
    end
  end

  context 'when publishing a single draft' do
    let(:reviewer_state) { 'approved' }

    subject(:result) do
      described_class.new(project: project, current_user: reviewer, params: params)
        .execute(merge_request, draft: merge_request.draft_notes.first)
    end

    it 'approves after the note and announces the approval', :aggregate_failures do
      expect(result).to include(status: :success)
      expect(snapshots.pluck(:step, :approved)).to eq([[:note_created, false], [:announced, true]])
      expect(published_events.sole[:data]).to include(reviewer_state: 'approved')
    end
  end

  describe '#publishes_draft_notes?' do
    let(:service) { described_class.new(project: project, current_user: reviewer, params: params) }

    it 'is true while the reviewer has drafts' do
      expect(service.publishes_draft_notes?(merge_request)).to be(true)
    end

    it 'is false when there is nothing to publish' do
      DraftNote.where(merge_request: merge_request).delete_all

      expect(service.publishes_draft_notes?(merge_request)).to be(false)
    end
  end
end
