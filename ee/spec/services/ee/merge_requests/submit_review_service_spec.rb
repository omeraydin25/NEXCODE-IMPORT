# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeRequests::SubmitReviewService, feature_category: :code_review_workflow do
  let_it_be(:reviewer) { create(:user) }
  let_it_be(:other_approver) { create(:user) }

  let(:project) do
    create(:project, :repository, only_allow_merge_if_all_discussions_are_resolved: threads_must_resolve).tap do |p|
      p.add_maintainer(reviewer)
      p.add_maintainer(other_approver)
      p.update!(merge_pipelines_enabled: true, merge_trains_enabled: true)
    end
  end

  let(:threads_must_resolve) { true }

  let(:merge_request) do
    create(:merge_request, :with_merge_request_pipeline, :add_to_merge_train_when_checks_pass,
      source_project: project, target_project: project, source_branch: 'feature', target_branch: 'master').tap do |mr|
      create(:merge_request_reviewer, merge_request: mr, reviewer: reviewer)
      create(:any_approver_rule, merge_request: mr, approvals_required: 1)
      mr.update_head_pipeline
      mr.diff_head_pipeline.succeed!
    end
  end

  def submit(reviewer_state, **params)
    described_class.new(project: project, current_user: reviewer, params: { reviewer_state: reviewer_state, **params })
      .execute(merge_request)
  end

  def on_train?
    merge_request.reset.merge_train_car.present?
  end

  def open_thread(author)
    create(:discussion_note_on_merge_request, noteable: merge_request, project: project, author: author)
  end

  before do
    stub_licensed_features(merge_trains: true, merge_pipelines: true, merge_request_approvers: true,
      multiple_merge_request_reviewers: true, requested_changes_block_merge_request: true)

    # Production re-checks moments after the event; running the re-check at once is the worst case for ordering.
    [MergeRequests::ProcessAutoMergeFromEventWorker, AutoMergeProcessWorker].each do |worker|
      allow(worker).to receive(:perform_async) do |*args|
        Gitlab::QueryLimiting.without_counting { worker.new.perform(*args) }
      end
    end
  end

  context 'when approving' do
    it 'adds the merge request to the train when the review opens no thread' do
      submit('approved')

      expect(on_train?).to be(true)
    end

    it 'keeps the merge request off the train while the review opens a thread', :aggregate_failures do
      create(:draft_note, merge_request: merge_request, author: reviewer, note: 'a new thread')

      submit('approved')

      expect(merge_request.approved_by?(reviewer)).to be(true)
      expect(on_train?).to be(false)
    end
  end

  context 'when requesting changes in a review that resolves the last open thread' do
    before do
      create(:approval, merge_request: merge_request, user: other_approver)
      thread = open_thread(other_approver)
      create(:draft_note, merge_request: merge_request, author: reviewer, note: 'fixed, resolving',
        discussion_id: thread.discussion_id, resolve_discussion: true)
    end

    it 'adds the merge request to the train when the review only comments' do
      submit(nil)

      expect(on_train?).to be(true)
    end

    it 'keeps the merge request off the train' do
      submit('requested_changes')

      expect(on_train?).to be(false)
    end
  end

  context 'when another approval lands while the review is being published' do
    let(:threads_must_resolve) { false }

    before do
      create(:draft_note, merge_request: merge_request, author: reviewer, note: 'please change this')

      allow_next_instance_of(DraftNotes::PublishService) do |service|
        allow(service).to receive(:keep_around_commits).and_wrap_original do |original, *args|
          original.call(*args)
          MergeRequests::ApprovalService.new(project: project, current_user: other_approver).execute(merge_request)
        end
      end
    end

    it 'keeps the merge request off the train when the review requests changes' do
      submit('requested_changes')

      expect(on_train?).to be(false)
    end

    it 'adds the merge request to the train when the review only comments' do
      submit(nil)

      expect(on_train?).to be(true)
    end
  end

  context 'when submitting as reviewed with clear_requested_changes' do
    it 'clears the requested changes', :aggregate_failures do
      merge_request.create_requested_changes(reviewer)

      expect(submit('reviewed', clear_requested_changes: true)[:decision]).to include(state: 'reviewed')
      expect(merge_request.requested_changes_for_users(reviewer.id)).to be_empty
    end

    it 'logs and still submits the review when there is nothing to clear', :aggregate_failures do
      allow(Gitlab::AppLogger).to receive(:warn).and_call_original

      expect(submit('reviewed', clear_requested_changes: true)[:decision]).to include(state: 'reviewed')
      expect(Gitlab::AppLogger).to have_received(:warn).with(
        message: a_string_including('requested changes not cleared'), merge_request_id: merge_request.id
      )
    end
  end
end
