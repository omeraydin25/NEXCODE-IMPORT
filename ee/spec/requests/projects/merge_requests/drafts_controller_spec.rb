# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::MergeRequests::DraftsController, feature_category: :code_review_workflow do
  describe 'POST #publish' do
    # Auto-merge adds this merge request to the merge train once every thread is resolved and it has one approval.
    context 'when approving a merge request that waits to join the merge train' do
      let_it_be_with_reload(:project) do
        create(:project, :repository, only_allow_merge_if_all_discussions_are_resolved: true)
      end

      let_it_be(:author) { create(:user, maintainer_of: project) }
      let_it_be(:reviewer) { create(:user, maintainer_of: project) }

      let(:merge_request) do
        create(:merge_request, :with_merge_request_pipeline, :add_to_merge_train_when_checks_pass,
          author: author, source_project: project, source_branch: 'feature',
          target_project: project, target_branch: 'master')
      end

      before do
        stub_licensed_features(merge_trains: true, merge_pipelines: true, merge_request_approvers: true)
        project.update!(merge_pipelines_enabled: true, merge_trains_enabled: true)

        # In production these workers re-check the merge request moments after an event asks for it.
        # Running them at once is the worst case for ordering: the check sees only what exists by then.
        [MergeRequests::ProcessAutoMergeFromEventWorker, AutoMergeProcessWorker].each do |worker|
          allow(worker).to receive(:perform_async) do |*args|
            # The queries of a Sidekiq job do not count towards the limit of the web request.
            Gitlab::QueryLimiting.without_counting { worker.new.perform(*args) }
          end
        end

        create(:any_approver_rule, merge_request: merge_request, approvals_required: 1)
        merge_request.update_head_pipeline
        merge_request.diff_head_pipeline.succeed!

        sign_in(reviewer)
      end

      def approve_with_review
        post publish_project_merge_request_drafts_path(project, merge_request, format: :json),
          params: { reviewer_state: 'approved' }
      end

      context 'when the review opens a thread' do
        where(ordered_review_decisions: [true, false])

        with_them do
          before do
            stub_feature_flags(ordered_review_decisions: ordered_review_decisions)
            create(:draft_note, merge_request: merge_request, author: reviewer)
          end

          it 'approves without letting auto-merge pass the open thread', :aggregate_failures do
            approve_with_review

            expect(merge_request.approvals.sole.user).to eq(reviewer)
            expect(merge_request.notes.user.sole).to be_to_be_resolved
            expect(merge_request.reset).not_to be_on_train
            expect(merge_request).to be_auto_merge_enabled
          end
        end
      end

      context 'when requesting changes in a review whose reply resolves the last thread' do
        let_it_be(:approver) { create(:user, maintainer_of: project) }

        before do
          stub_feature_flags(ordered_review_decisions: true)
          stub_licensed_features(merge_trains: true, merge_pipelines: true, merge_request_approvers: true,
            requested_changes_block_merge_request: true)
          create(:approval, merge_request: merge_request, user: approver)
          discussion = create(:discussion_note_on_merge_request, noteable: merge_request, project: project).discussion
          create(:draft_note, merge_request: merge_request, author: reviewer,
            discussion_id: discussion.id, resolve_discussion: true)
        end

        it 'requests changes without letting auto-merge pass the resolved thread', :aggregate_failures do
          post publish_project_merge_request_drafts_path(project, merge_request, format: :json),
            params: { reviewer_state: 'requested_changes' }

          expect(merge_request.find_reviewer(reviewer)).to be_requested_changes
          expect(merge_request.reset).not_to be_on_train
          expect(merge_request).to be_auto_merge_enabled
        end
      end

      context 'when the review opens no thread' do
        it 'adds the merge request to the merge train' do
          approve_with_review

          expect(merge_request.reset).to be_on_train
        end
      end
    end
  end
end
