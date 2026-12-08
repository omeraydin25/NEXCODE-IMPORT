# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CodeReview::CreateCommentsService, feature_category: :dap_code_review do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }
  let_it_be(:review_bot) { create(:user, :duo_code_review_bot) }

  let(:review_output) { { findings: [] }.to_json }
  let(:workflow_id) { nil }
  let(:progress_note) { nil }
  let(:service) do
    described_class.new(
      user: user,
      merge_request: merge_request,
      review_output: review_output,
      progress_note: progress_note,
      workflow_id: workflow_id
    )
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    context 'when progress note is present' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:process_result) { ServiceResponse.success(message: 'Success', payload: { draft_notes: [] }) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)
      end

      it 'deletes the progress note in ensure block' do
        expect(progress_note).to receive(:destroy)
        execute
      end

      it 'updates review state to reviewed' do
        expect_next_instance_of(MergeRequests::UpdateReviewerStateService) do |instance|
          expect(instance).to receive(:execute).with(merge_request, 'reviewed')
        end
        execute
      end
    end

    context 'when ProcessCommentsService returns an error' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:error_message) { 'Processing failed' }
      let(:process_result) do
        ServiceResponse.error(
          message: error_message,
          payload: { create_todo: true }
        )
      end

      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(progress_note).to receive(:destroy)
      end

      it 'returns an error response' do
        expect(execute).to be_error
        expect(execute.message).to eq(error_message)
      end

      it 'updates progress note with todo' do
        expect(service).to receive(:update_progress_note).with(error_message, with_todo: true)
        execute
      end
    end

    context 'when ProcessCommentsService returns an error without create_todo in payload' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:error_message) { 'Processing failed' }
      let(:process_result) { ServiceResponse.error(message: error_message, payload: {}) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(progress_note).to receive(:destroy)
      end

      it 'returns an error response' do
        expect(execute).to be_error
      end

      it 'updates progress note without creating a todo' do
        expect(service).to receive(:update_progress_note).with(error_message, with_todo: false)
        execute
      end
    end

    context 'when ProcessCommentsService returns success with draft notes' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:draft_note) { instance_double(DraftNote) }
      let(:draft_notes) { [draft_note] }
      let(:summary) { 'Review summary' }
      let(:metrics) do
        instance_double(
          Ai::DuoWorkflows::CodeReview::ProcessCommentsService::Metrics,
          total_comments: 1,
          comments_with_valid_path: 1,
          comments_with_valid_line: 1,
          comments_with_custom_instructions: 0,
          comments_line_matched_by_content: 0,
          draft_notes_created: 1,
          comments_by_severity: {}
        )
      end

      let(:process_result) do
        ServiceResponse.success(
          message: summary,
          payload: {
            draft_notes: draft_notes,
            metrics: metrics
          }
        )
      end

      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      let(:publish_service) { instance_double(DraftNotes::PublishService, execute: { status: :success }) }

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService).to receive(:new).and_return(process_service)
        allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(true)
        allow(DraftNote).to receive(:bulk_insert_and_keep_commits!)
        allow(DraftNotes::PublishService).to receive(:new).and_return(publish_service)
        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(service).to receive(:track_review_merge_request_event)
        allow(progress_note).to receive(:destroy)
      end

      it 'returns success' do
        expect(execute).to be_success
      end

      it 'publishes draft notes' do
        expect(DraftNote).to receive(:bulk_insert_and_keep_commits!).with(draft_notes, batch_size: 20)
        expect(DraftNotes::PublishService).to receive(:new)
          .with(merge_request, review_bot, hash_including(:summary_note)).and_return(publish_service)
        expect(publish_service).to receive(:execute).with(executing_user: user).and_return({ status: :success })
        execute
      end

      it 'logs metrics' do
        expect(service).to receive(:log_metrics).with(metrics)
        execute
      end

      it 'tracks the correct event' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('post_comment_duo_code_review_on_diff', additional_properties: { value: 1 })
        execute
      end
    end

    context 'when ProcessCommentsService returns success with no draft notes' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:message) { 'No comments to add' }
      let(:process_result) do
        ServiceResponse.success(
          message: message,
          payload: { draft_notes: [] }
        )
      end

      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(service).to receive(:track_review_merge_request_event)
        allow(progress_note).to receive(:destroy)
      end

      it 'returns success' do
        expect(execute).to be_success
      end

      it 'updates progress note with todo' do
        expect(service).to receive(:update_progress_note).with(message, with_todo: true)
        execute
      end

      it 'tracks the no issues event' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('find_no_issues_duo_code_review_after_review')
        execute
      end

      it 'does not publish draft notes' do
        expect(service).not_to receive(:publish_draft_notes)
        execute
      end
    end

    context 'when draft_notes key is absent from the ProcessCommentsService payload' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:process_result) { ServiceResponse.success(message: 'OK', payload: {}) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(service).to receive(:track_review_merge_request_event)
        allow(progress_note).to receive(:destroy)
      end

      it 'returns success' do
        expect(execute).to be_success
      end

      it 'takes the empty-notes path without raising' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('find_no_issues_duo_code_review_after_review')
        execute
      end
    end

    context 'when progress_note is nil' do
      # Uses the top-level default: let(:progress_note) { nil }
      let(:process_result) { ServiceResponse.success(message: 'OK', payload: { draft_notes: [] }) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_review_state)
        allow(service).to receive(:track_review_merge_request_event)
      end

      it 'returns success without raising' do
        expect(execute).to be_success
      end

      it 'does not create any notes' do
        expect(Notes::CreateService).not_to receive(:new)
        execute
      end
    end

    context 'when a StandardError occurs' do
      let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
      let(:error) { StandardError.new('Something went wrong') }

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_raise(error)

        allow(service).to receive(:track_review_merge_request_exception)
        allow(service).to receive(:track_review_merge_request_event)
        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(progress_note).to receive(:destroy)
      end

      it 'returns an error with generic message' do
        expect(execute).to be_error
        expect(execute.message).to include('I have encountered some problems')
      end

      it 'tracks the exception' do
        expect(service).to receive(:track_review_merge_request_exception).with(error)
        execute
      end

      it 'tracks the error event' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('encounter_duo_code_review_error_during_review')
        execute
      end

      it 'updates progress note with todo' do
        expect(service).to receive(:update_progress_note)
          .with(a_string_including('I have encountered some problems'), with_todo: true)
        execute
      end

      it 'still cleans up resources' do
        expect(progress_note).to receive(:destroy)
        expect(service).to receive(:update_review_state).with('reviewed')
        execute
      end
    end
  end

  describe 'recording a review decision' do
    subject(:execute) { service.execute }

    let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
    let(:no_issues_found) { false }
    let(:draft_notes) { [] }
    let(:metrics) { Ai::DuoWorkflows::CodeReview::ProcessCommentsService::Metrics.new }

    let(:process_result) do
      ServiceResponse.success(
        message: 'Review complete',
        payload: {
          draft_notes: draft_notes,
          metrics: metrics,
          no_issues_found: no_issues_found
        }
      )
    end

    let(:process_service) do
      instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
    end

    before do
      stub_feature_flags(duo_code_review_response_logging: false)
      allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
        .to receive(:new).and_return(process_service)
      allow(service).to receive(:update_progress_note)
      allow(service).to receive(:track_review_merge_request_event)
      allow(progress_note).to receive(:destroy)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(true)
    end

    shared_examples 'reaches no decision' do
      it 'marks the review as reviewed without approving' do
        expect(MergeRequests::ApprovalService).not_to receive(:new)
        expect(service).to receive(:update_review_state).with('reviewed')

        execute
      end

      it 'does not record an audit event' do
        stub_licensed_features(audit_events: true)

        expect { execute }.not_to change { AuditEvents::ProjectAuditEvent.count }
      end
    end

    context 'when decisions are enabled' do
      before do
        allow(::Gitlab::Duo::CodeReview).to receive(:decisions_settings_available?).with(project).and_return(true)
        project.update!(duo_code_review_decisions_enabled: true)
      end

      context 'when no issues were found' do
        let_it_be(:workflow) do
          create(:duo_workflows_workflow, project: project, user: user, merge_request: merge_request,
            workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference)
        end

        let(:no_issues_found) { true }
        let(:workflow_id) { workflow.id }
        let(:reviewed_head_sha) { OpenSSL::Digest::SHA256.hexdigest('reviewed')[0, 40] }
        # Not merge_request.merge_request_diff: the shared record caches it across examples.
        let(:merge_request_diffs) { MergeRequestDiff.where(merge_request_id: merge_request.id) }

        before do
          merge_request_diffs.update_all(head_commit_sha: reviewed_head_sha)
          allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, workflow).and_return(true)
          allow(merge_request).to receive(:diff_head_sha).and_return(reviewed_head_sha)
        end

        shared_examples 'refuses to approve' do
          it 'does not approve and marks the review as reviewed' do
            expect(MergeRequests::ApprovalService).not_to receive(:new)
            expect(service).to receive(:update_review_state).with('reviewed')

            execute
          end
        end

        shared_examples 'refuses because the merge request changed during the review' do
          it_behaves_like 'refuses to approve'

          it 'logs the skipped approval' do
            expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
              event: 'duo_code_review_approval_skipped', approval_skip_reason: 'changed_during_review'))

            execute
          end

          it 'puts the changed-during-review note before the review message' do
            changed_note = ::Gitlab::Duo::CodeReview::Messages.changed_during_review(reviewed_head_sha)

            expect(service).to receive(:update_progress_note)
              .with("#{changed_note}\n\nReview complete", with_todo: true).once

            execute
          end
        end

        shared_examples 'refuses because the reviewed version is unknown' do
          it_behaves_like 'refuses to approve'

          it 'keeps the no-issues note' do
            expect(service).to receive(:update_progress_note).with('Review complete', with_todo: true)

            execute
          end

          it 'logs that the reviewed version is unknown' do
            expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
              event: 'duo_code_review_approval_skipped', approval_skip_reason: 'reviewed_version_unknown'))

            execute
          end
        end

        it 'approves the version it reviewed' do
          expect(MergeRequests::ApprovalService).to receive(:new)
            .with(project: project, current_user: review_bot, params: { sha: reviewed_head_sha },
              reviewed_diff: merge_request_diffs.order(:id).first)
            .and_call_original

          execute
        end

        it 'does not fall back to marking the review as reviewed' do
          allow_next_instance_of(MergeRequests::ApprovalService) do |instance|
            allow(instance).to receive(:execute).and_return(ServiceResponse.success)
          end

          expect(service).not_to receive(:update_review_state).with('reviewed')

          execute
        end

        it 'approves through the real approval service and tracks the approval', :clean_gitlab_redis_shared_state do
          allow(service).to receive(:track_review_merge_request_event).and_call_original

          expect { execute }
            .to trigger_internal_events('approve_merge_request_duo_code_review')
            .with(user: user, project: project, additional_properties: { property: merge_request.id.to_s })
            .and increment_usage_metrics(
              'counts.count_total_approve_merge_request_duo_code_review',
              'counts.count_total_approve_merge_request_duo_code_review_monthly',
              'counts.count_total_approve_merge_request_duo_code_review_weekly',
              'redis_hll_counters.count_distinct_property_from_approve_merge_request_duo_code_review_monthly',
              'redis_hll_counters.count_distinct_property_from_approve_merge_request_duo_code_review_weekly'
            )

          expect(merge_request.approved_by_users.reload).to include(review_bot)
        end

        it 'records an audit event authored by the bot', :aggregate_failures do
          stub_licensed_features(audit_events: true)

          expect { execute }.to change { AuditEvents::ProjectAuditEvent.count }.by(1)
          expect(AuditEvents::ProjectAuditEvent.order(:id).last).to have_attributes(
            author_id: review_bot.id,
            target_id: merge_request.id,
            details: include(event_name: 'duo_code_review_approved')
          )
        end

        context 'when the approval fails' do
          before do
            allow_next_instance_of(MergeRequests::ApprovalService) do |instance|
              allow(instance).to receive(:execute)
                .and_return(ServiceResponse.error(message: 'error', reason: :diff_changed))
            end
            allow(service).to receive(:track_review_merge_request_event).and_call_original
          end

          it 'logs the reason of the approval service' do
            expect(Gitlab::AppLogger).to receive(:info).with(hash_including(
              event: 'duo_code_review_approval_skipped', approval_skip_reason: 'diff_changed'))

            execute
          end

          it 'does not track the approval' do
            expect { execute }.not_to trigger_internal_events('approve_merge_request_duo_code_review')
          end

          it 'does not record an audit event' do
            stub_licensed_features(audit_events: true)

            expect { execute }.not_to change { AuditEvents::ProjectAuditEvent.count }
          end
        end

        context 'when the head moved after the review started' do
          before do
            allow(merge_request).to receive(:diff_head_sha).and_return('0' * 40)
          end

          it_behaves_like 'refuses because the merge request changed during the review'
        end

        context 'when a new version with the same head was created after the review started' do
          let(:reviewed_patch_id) { OpenSSL::Digest::SHA256.hexdigest('reviewed patch')[0, 40] }
          let(:new_patch_id) { reviewed_patch_id }
          let(:new_diff) do
            create(:merge_request_diff, merge_request: merge_request, head_commit_sha: reviewed_head_sha,
              created_at: workflow.created_at + 1.minute).tap { |diff| diff.update_column(:patch_id_sha, new_patch_id) }
          end

          before do
            merge_request_diffs.update_all(patch_id_sha: reviewed_patch_id)
            allow(merge_request).to receive(:merge_request_diff).and_return(new_diff)
          end

          it 'approves when the diff is unchanged' do
            expect(MergeRequests::ApprovalService).to receive(:new)
              .with(project: project, current_user: review_bot, params: { sha: reviewed_head_sha },
                reviewed_diff: merge_request_diffs.order(:id).first)
              .and_call_original

            execute
          end

          context 'when the diff changed' do
            let(:new_patch_id) { OpenSSL::Digest::SHA256.hexdigest('retargeted patch')[0, 40] }

            it_behaves_like 'refuses because the merge request changed during the review'
          end

          context 'when neither version has a patch ID' do
            let(:reviewed_patch_id) { nil }

            it_behaves_like 'refuses because the merge request changed during the review'
          end
        end

        context 'when no version existed when the review started' do
          before do
            Ai::DuoWorkflows::Workflow.where(id: workflow.id)
              .update_all(created_at: merge_request_diffs.minimum(:created_at) - 1.minute)
          end

          it_behaves_like 'refuses because the reviewed version is unknown'
        end

        context 'when the workflow belongs to another merge request' do
          let(:workflow_id) do
            create(:duo_workflows_workflow, project: project, user: user,
              merge_request: create(:merge_request, source_project: project, source_branch: 'other'),
              workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference).id
          end

          before do
            allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, anything).and_return(true)
          end

          it_behaves_like 'refuses because the reviewed version is unknown'
        end

        context 'when there is no workflow' do
          let(:workflow_id) { nil }

          it_behaves_like 'refuses because the reviewed version is unknown'
        end

        context 'when the reviewed version has no head commit' do
          before do
            merge_request_diffs.update_all(head_commit_sha: nil)
          end

          it_behaves_like 'refuses because the reviewed version is unknown'
        end
      end

      context 'when comments were left' do
        let(:draft_notes) { [build(:draft_note, merge_request: merge_request, author: review_bot)] }

        before do
          allow(service).to receive(:publish_draft_notes)
          allow(service).to receive(:update_review_state).and_return({ status: :success })
        end

        it 'requests changes' do
          expect(service).to receive(:update_review_state).with('requested_changes')

          execute
        end

        it 'does not approve' do
          expect(MergeRequests::ApprovalService).not_to receive(:new)

          execute
        end

        context 'with the real reviewer state service' do
          let(:merge_request) do
            create(:merge_request, source_project: project, source_branch: 'duo-requested-changes',
              override_requested_changes: override_requested_changes).tap do |merge_request|
              create(:merge_request_reviewer, merge_request: merge_request, reviewer: review_bot)
            end
          end

          let(:override_requested_changes) { false }

          before do
            stub_licensed_features(audit_events: true)
            allow(service).to receive(:update_review_state).and_call_original
          end

          where(:override_requested_changes) { [false, true] }

          with_them do
            it 'records an audit event authored by the bot' do
              expect { execute }.to change { AuditEvents::ProjectAuditEvent.count }.by(1)
              expect(AuditEvents::ProjectAuditEvent.order(:id).last).to have_attributes(
                author_id: review_bot.id,
                details: include(
                  event_name: 'duo_code_review_changes_requested',
                  override_requested_changes: override_requested_changes
                )
              )
            end
          end

          it 'keeps the request for changes when the audit event fails', :aggregate_failures do
            allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(ActiveRecord::StatementInvalid)

            expect(execute).to be_success
            expect(merge_request.find_reviewer(review_bot)).to be_requested_changes
          end
        end

        it 'does not record an audit event when the request for changes fails' do
          stub_licensed_features(audit_events: true)
          allow(service).to receive(:update_review_state).and_return({ status: :error })

          expect { execute }.not_to change { AuditEvents::ProjectAuditEvent.count }
        end
      end

      context 'when no comments were left' do
        it 'marks the review as reviewed' do
          expect(service).to receive(:update_review_state).with('reviewed')

          execute
        end

        context 'when the bot already requested changes on an earlier review' do
          before do
            create(:merge_request_requested_changes, merge_request: merge_request, project: project, user: review_bot)
          end

          it 'marks the review as reviewed and leaves the standing request in place' do
            expect(service).to receive(:update_review_state).with('reviewed')

            expect { execute }.not_to change {
              MergeRequests::RequestedChange.where(merge_request: merge_request).count
            }
          end
        end
      end
    end

    context 'when the project setting is off' do
      let(:no_issues_found) { true }

      before do
        allow(::Gitlab::Duo::CodeReview).to receive(:decisions_settings_available?).with(project).and_return(true)
        project.update!(duo_code_review_decisions_enabled: false)
      end

      it_behaves_like 'reaches no decision'

      context 'when the head moved during the review' do
        let(:workflow_id) do
          create(:duo_workflows_workflow, project: project, user: user, merge_request: merge_request,
            workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference).id
        end

        before do
          MergeRequestDiff.where(merge_request_id: merge_request.id)
            .update_all(head_commit_sha: OpenSSL::Digest::SHA256.hexdigest('reviewed')[0, 40])
          allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, anything).and_return(true)
          allow(merge_request).to receive(:diff_head_sha).and_return('0' * 40)
        end

        it 'keeps the no-issues note' do
          expect(service).to receive(:update_progress_note).with('Review complete', with_todo: true)

          execute
        end
      end
    end

    context 'when the user cannot create notes' do
      let(:no_issues_found) { true }

      before do
        allow(::Gitlab::Duo::CodeReview).to receive(:decisions_settings_available?).with(project).and_return(true)
        project.update!(duo_code_review_decisions_enabled: true)
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(false)
      end

      it_behaves_like 'reaches no decision'
    end

    context 'when decisions settings are not available' do
      let(:no_issues_found) { true }

      before do
        allow(::Gitlab::Duo::CodeReview).to receive(:decisions_settings_available?).with(project).and_return(false)
        project.update!(duo_code_review_decisions_enabled: true)
      end

      it_behaves_like 'reaches no decision'
    end
  end

  describe 'approving a merge request that changed during the review' do
    let(:repo_project) { create(:project, :repository, group: group) }
    let(:repo_merge_request) do
      create(:merge_request, source_project: repo_project, source_branch: 'feature', target_branch: 'master')
    end

    let(:repo_workflow) do
      create(:duo_workflows_workflow, project: repo_project, user: user, merge_request: repo_merge_request,
        workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference)
    end

    let(:process_result) do
      ServiceResponse.success(
        message: 'Review complete',
        payload: { draft_notes: [], metrics: Ai::DuoWorkflows::CodeReview::ProcessCommentsService::Metrics.new,
                   no_issues_found: true }
      )
    end

    # Loads the merge request fresh, as PublishCommentsWorker does.
    let(:service) do
      described_class.new(user: user, merge_request: MergeRequest.find(repo_merge_request.id),
        review_output: review_output, progress_note: repo_progress_note, workflow_id: repo_workflow.id)
    end

    let(:repo_progress_note) { nil }

    let(:bot_approval) { Approval.find_by(merge_request_id: repo_merge_request.id, user: review_bot) }

    before do
      repo_workflow
      stub_feature_flags(duo_code_review_response_logging: false)
      allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService).to receive(:new)
        .and_return(instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result))
      allow(::Gitlab::Duo::CodeReview).to receive(:available?).with(repo_project).and_return(true)
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?).with(user, :create_note, anything).and_return(true)
      allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, anything).and_return(true)
      allow(::Gitlab::Duo::CodeReview).to receive(:decisions_settings_available?).with(repo_project).and_return(true)
      repo_project.update!(duo_code_review_decisions_enabled: true)
    end

    it 'approves the reviewed version when nothing was pushed' do
      reviewed_patch_id = repo_merge_request.current_patch_id_sha

      service.execute

      expect(bot_approval.patch_id_sha).to eq(reviewed_patch_id)
    end

    it 'does not approve a head pushed after the review started' do
      repo_project.repository.create_file(
        repo_merge_request.author, 'pushed_during_review.rb', "puts 'unreviewed'\n",
        message: 'Pushed while Duo was reviewing', branch_name: repo_merge_request.source_branch
      )
      MergeRequest.find(repo_merge_request.id).reload_diff(repo_merge_request.author)

      service.execute

      expect(bot_approval).to be_nil
    end

    it 'does not approve when a push during the review was reverted' do
      reviewed_head_sha = repo_merge_request.diff_head_sha
      repo_project.repository.create_file(
        repo_merge_request.author, 'pushed_during_review.rb', "puts 'unreviewed'\n",
        message: 'Pushed while Duo was reviewing', branch_name: repo_merge_request.source_branch
      )
      MergeRequest.find(repo_merge_request.id).reload_diff(repo_merge_request.author)
      repo_project.repository.write_ref("refs/heads/#{repo_merge_request.source_branch}", reviewed_head_sha)
      repo_project.repository.expire_branches_cache
      MergeRequest.find(repo_merge_request.id).reload_diff(repo_merge_request.author)

      service.execute

      expect(repo_merge_request.merge_request_diffs.count).to eq(3)
      expect(bot_approval).to be_nil
    end

    context 'when the merge request is retargeted during the review' do
      let(:merge_base) do
        repo_project.repository.merge_base(repo_merge_request.target_branch_sha, repo_merge_request.diff_head_sha)
      end

      def retarget_to(commit_sha)
        repo_project.repository.add_branch(repo_merge_request.author, 'retarget', commit_sha)
        retargeted = MergeRequest.find(repo_merge_request.id)
        retargeted.update!(target_branch: 'retarget')
        retargeted.reload_diff(repo_merge_request.author)
      end

      it 'does not approve when the diff changed' do
        retarget_to(repo_project.repository.commit(merge_base).parent_id)

        service.execute

        expect(bot_approval).to be_nil
      end

      it 'does not approve when it was retargeted away and back', :aggregate_failures do
        reviewed_patch_id = repo_merge_request.current_patch_id_sha
        retarget_to(repo_project.repository.commit(merge_base).parent_id)
        retargeted_back = MergeRequest.find(repo_merge_request.id)
        retargeted_back.update!(target_branch: repo_merge_request.target_branch)
        retargeted_back.reload_diff(repo_merge_request.author)

        service.execute

        expect(MergeRequest.find(repo_merge_request.id).current_patch_id_sha).to eq(reviewed_patch_id)
        expect(bot_approval).to be_nil
      end

      it 'does not approve when the diff changed and the reviewed version has no stored patch ID' do
        repo_merge_request.merge_request_diff.update_column(:patch_id_sha, nil)
        retarget_to(repo_project.repository.commit(merge_base).parent_id)

        service.execute

        expect(bot_approval).to be_nil
      end

      context 'when computing a patch ID raises a Gitaly error' do
        let(:repo_progress_note) { create(:note, noteable: repo_merge_request, project: repo_project) }

        [
          ::Gitlab::Git::ResourceExhaustedError.new('exhausted'),
          ArgumentError.new('invalid argument')
        ].each do |gitaly_error|
          it "posts the review and does not approve on #{gitaly_error.class}" do
            reviewed_sha = repo_merge_request.diff_head_sha
            repo_merge_request.merge_request_diff.update_column(:patch_id_sha, nil)
            retarget_to(repo_project.repository.commit(merge_base).parent_id)
            allow_next_instance_of(Gitlab::Git::Repository) do |repository|
              allow(repository).to receive(:get_patch_id).and_raise(gitaly_error)
            end

            expect(service.execute).to be_success
            expect(bot_approval).to be_nil
            expect(repo_merge_request.notes.authored_by(review_bot).last.note).to eq(
              "#{::Gitlab::Duo::CodeReview::Messages.changed_during_review(reviewed_sha)}\n\nReview complete"
            )
          end
        end
      end

      it 'approves when the diff is unchanged' do
        reviewed_patch_id = repo_merge_request.current_patch_id_sha
        retarget_to(merge_base)

        service.execute

        expect(bot_approval.patch_id_sha).to eq(reviewed_patch_id)
      end
    end

    context 'when the merge request was retargeted before the review started' do
      it 'approves the retargeted version' do
        merge_base = repo_project.repository.merge_base(
          repo_merge_request.target_branch_sha, repo_merge_request.diff_head_sha)
        repo_project.repository.add_branch(
          repo_merge_request.author, 'retarget', repo_project.repository.commit(merge_base).parent_id)
        retargeted = MergeRequest.find(repo_merge_request.id)
        retargeted.update!(target_branch: 'retarget')
        retargeted.reload_diff(repo_merge_request.author)
        repo_workflow.update_column(:created_at, 1.minute.from_now)
        reviewed_patch_id = MergeRequest.find(repo_merge_request.id).current_patch_id_sha

        service.execute

        expect(bot_approval.patch_id_sha).to eq(reviewed_patch_id)
      end
    end
  end

  describe '#publish_draft_notes' do
    let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }
    let(:draft_note) { instance_double(DraftNote) }
    let(:draft_notes) { [draft_note] }
    let(:summary) { 'Review summary' }

    context 'when user can create notes' do
      let(:publish_service) { instance_double(DraftNotes::PublishService) }

      before do
        allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(true)
        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:track_review_merge_request_event)
      end

      it 'bulk inserts draft notes and publishes them with the summary note' do
        expect(DraftNote).to receive(:bulk_insert_and_keep_commits!)
          .with(draft_notes, batch_size: 20)
        expect(DraftNotes::PublishService).to receive(:new)
          .with(
            merge_request,
            review_bot,
            { summary_note: { noteable: merge_request, note: summary, workflow_id: nil } }
          )
          .and_return(publish_service)
        expect(publish_service).to receive(:execute).with(executing_user: user).and_return({ status: :success })
        expect(service).not_to receive(:update_progress_note)

        service.send(:publish_draft_notes, draft_notes, summary, {})
      end

      it 'stores the findings of the published review' do
        workflow = build_stubbed(:duo_workflows_workflow)
        allow(service).to receive(:workflow).and_return(workflow)
        comments_by_draft_note = { draft_note => instance_double(Ai::DuoWorkflows::CodeReview::FindingsParser::Comment) }
        allow(DraftNote).to receive(:bulk_insert_and_keep_commits!)
        publish_result = { status: :success, review_id: non_existing_record_id }
        allow(DraftNotes::PublishService).to receive(:new)
          .and_return(instance_double(DraftNotes::PublishService, execute: publish_result))

        expect_next_instance_of(
          Ai::DuoWorkflows::CodeReview::StoreFindingsService,
          merge_request: merge_request,
          review_id: non_existing_record_id,
          comments_by_draft_note: comments_by_draft_note,
          workflow: workflow
        ) do |store_service|
          expect(store_service).to receive(:execute)
        end

        service.send(:publish_draft_notes, draft_notes, summary, comments_by_draft_note)
      end

      context 'when progress_note is nil' do
        let(:progress_note) { nil }

        it 'publishes the draft notes without a summary note' do
          allow(DraftNote).to receive(:bulk_insert_and_keep_commits!)
          expect(DraftNotes::PublishService).to receive(:new)
            .with(merge_request, review_bot, {})
            .and_return(instance_double(DraftNotes::PublishService, execute: { status: :success }))

          service.send(:publish_draft_notes, draft_notes, summary, {})
        end
      end

      it 'tracks the comment event with count' do
        allow(DraftNote).to receive(:bulk_insert_and_keep_commits!)
        publish_service = instance_double(DraftNotes::PublishService, execute: { status: :success })
        allow(DraftNotes::PublishService).to receive(:new).and_return(publish_service)

        expect(service).to receive(:track_review_merge_request_event)
          .with('post_comment_duo_code_review_on_diff', additional_properties: { value: 1 })

        service.send(:publish_draft_notes, draft_notes, summary, {})
      end
    end

    context 'when user cannot create notes' do
      before do
        allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(false)
      end

      it 'does not publish draft notes' do
        expect(DraftNote).not_to receive(:bulk_insert_and_keep_commits!)
        expect(DraftNotes::PublishService).not_to receive(:new)

        service.send(:publish_draft_notes, draft_notes, summary, {})
      end
    end

    context 'when draft notes are empty' do
      let(:draft_notes) { [] }

      before do
        allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(true)
      end

      it 'does not publish draft notes' do
        expect(DraftNote).not_to receive(:bulk_insert_and_keep_commits!)
        expect(DraftNotes::PublishService).not_to receive(:new)

        service.send(:publish_draft_notes, draft_notes, summary, {})
      end
    end
  end

  describe '#log_metrics' do
    let(:metrics) do
      instance_double(
        Ai::DuoWorkflows::CodeReview::ProcessCommentsService::Metrics,
        total_comments: 5,
        comments_with_valid_path: 4,
        comments_with_valid_line: 3,
        comments_with_custom_instructions: 1,
        comments_line_matched_by_content: 2,
        draft_notes_created: 3,
        comments_by_severity: { 'critical' => 2, 'major' => 1 }
      )
    end

    context 'when duo_code_review_response_logging is enabled' do
      before do
        stub_feature_flags(duo_code_review_response_logging: true)
        allow(service).to receive(:log_review_merge_request_event)
      end

      it 'logs the metrics with correct attributes' do
        expect(service).to receive(:log_review_merge_request_event).with(
          message: "LLM response comments metrics",
          event: "review_merge_request_llm_response_comments",
          merge_request_id: merge_request.id,
          total_comments: 5,
          comments_with_valid_path: 4,
          comments_with_valid_line: 3,
          comments_with_custom_instructions: 1,
          comments_line_matched_by_content: 2,
          draft_notes_created: 3,
          comments_by_severity: { 'critical' => 2, 'major' => 1 }
        )

        service.send(:log_metrics, metrics)
      end
    end

    context 'when duo_code_review_response_logging is disabled' do
      before do
        stub_feature_flags(duo_code_review_response_logging: false)
        allow(service).to receive(:log_review_merge_request_event)
      end

      it 'does not log metrics' do
        expect(service).not_to receive(:log_review_merge_request_event)

        service.send(:log_metrics, metrics)
      end
    end
  end

  describe '#update_review_state' do
    let(:update_service) { instance_double(MergeRequests::UpdateReviewerStateService) }

    before do
      allow(Users::Internal).to receive(:duo_code_review_bot).and_return(review_bot)
    end

    it 'calls UpdateReviewerStateService' do
      expect(MergeRequests::UpdateReviewerStateService).to receive(:new)
        .with(project: project, current_user: review_bot, review_workflow_id: nil)
        .and_return(update_service)
      expect(update_service).to receive(:execute).with(merge_request, 'reviewed')

      service.send(:update_review_state, 'reviewed')
    end

    context 'with a review workflow' do
      let_it_be(:workflow) do
        create(:duo_workflows_workflow, project: project, user: user,
          workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference)
      end

      let(:workflow_id) { workflow.id }

      before_all do
        project.add_developer(user)
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        stub_ee_application_setting(duo_features_enabled: true)
        allow(user).to receive(:allowed_to_use?).with(:duo_agent_platform, anything).and_return(true)
      end

      it 'passes the review workflow to UpdateReviewerStateService' do
        expect(MergeRequests::UpdateReviewerStateService).to receive(:new)
          .with(project: project, current_user: review_bot, review_workflow_id: workflow.id)
          .and_return(update_service)
        expect(update_service).to receive(:execute).with(merge_request, 'requested_changes')

        service.send(:update_review_state, 'requested_changes')
      end

      context 'when the user cannot update the review workflow' do
        let(:workflow_id) do
          create(:duo_workflows_workflow, project: project, user: create(:user),
            workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference).id
        end

        it 'does not pass the workflow to UpdateReviewerStateService' do
          expect(MergeRequests::UpdateReviewerStateService).to receive(:new)
            .with(project: project, current_user: review_bot, review_workflow_id: nil)
            .and_return(update_service)
          expect(update_service).to receive(:execute).with(merge_request, 'requested_changes')

          service.send(:update_review_state, 'requested_changes')
        end
      end
    end

    context 'when merge_request is nil' do
      let(:merge_request) { nil }

      it 'does not call UpdateReviewerStateService' do
        expect(MergeRequests::UpdateReviewerStateService).not_to receive(:new)

        service.send(:update_review_state, 'reviewed')
      end
    end
  end

  describe 'comprehensive error handling' do
    subject(:execute) { service.execute }

    let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }

    context 'when ProcessCommentsService raises StandardError' do
      let(:original_error) { StandardError.new('Processing failed') }

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_raise(original_error)

        allow(service).to receive(:track_review_merge_request_exception)
        allow(service).to receive(:track_review_merge_request_event)
        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(progress_note).to receive(:destroy)
      end

      it 'handles the error gracefully' do
        result = execute
        expect(result).to be_error
        expect(result.message).to include('I have encountered some problems')
      end

      it 'tracks the original exception' do
        expect(service).to receive(:track_review_merge_request_exception).with(original_error)
        execute
      end

      it 'tracks the error event' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('encounter_duo_code_review_error_during_review')
        execute
      end

      it 'updates progress note with generic error message' do
        expect(service).to receive(:update_progress_note)
          .with(a_string_including('I have encountered some problems'), with_todo: true)
        execute
      end

      it 'still performs cleanup in ensure block' do
        expect(service).to receive(:update_review_state).with('reviewed')
        expect(progress_note).to receive(:destroy)
        execute
      end
    end

    context 'when update_progress_note fails' do
      let(:process_result) { ServiceResponse.success(message: 'Success', payload: { draft_notes: [] }) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      let(:notes_error) { StandardError.new('Notes service failed') }

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note).and_raise(notes_error)
        allow(service).to receive(:track_review_merge_request_exception)
        allow(service).to receive(:track_review_merge_request_event)
        allow(service).to receive(:update_review_state)
        allow(progress_note).to receive(:destroy)
      end

      it 'allows notes service errors to propagate' do
        expect { execute }.to raise_error(StandardError, 'Notes service failed')
      end

      it 'still tracks the original exception before the notes error' do
        expect(service).to receive(:track_review_merge_request_exception).ordered
        expect { execute }.to raise_error(StandardError, 'Notes service failed')
      end
    end

    context 'when progress_note destruction fails' do
      let(:process_result) { ServiceResponse.success(message: 'Success', payload: { draft_notes: [] }) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:update_review_state)
        allow(service).to receive(:track_review_merge_request_event)
        allow(progress_note).to receive(:destroy).and_raise('Destruction failed')
      end

      it 'allows destruction errors to propagate' do
        expect { execute }.to raise_error('Destruction failed')
      end
    end

    context 'when review state update fails' do
      let(:process_result) { ServiceResponse.success(message: 'Success', payload: { draft_notes: [] }) }
      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(service).to receive(:update_progress_note)
        allow(service).to receive(:track_review_merge_request_event)
        allow(service).to receive(:update_review_state).and_raise('State update failed')
        allow(progress_note).to receive(:destroy)
      end

      it 'allows state update errors to propagate' do
        expect { execute }.to raise_error('State update failed')
      end
    end
  end

  describe 'event tracking verification' do
    subject(:execute) { service.execute }

    let(:progress_note) { create(:note, noteable: merge_request, project: merge_request.project) }

    before do
      allow(service).to receive(:update_progress_note)
      allow(service).to receive(:update_review_state)
      allow(progress_note).to receive(:destroy)
    end

    context 'when draft notes are published' do
      let(:draft_note) { instance_double(DraftNote) }
      let(:draft_notes) { [draft_note, draft_note, draft_note] }
      let(:summary) { 'Review summary' }
      let(:process_result) do
        ServiceResponse.success(
          message: summary,
          payload: { draft_notes: draft_notes }
        )
      end

      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)

        allow(Ability).to receive(:allowed?).with(user, :create_note, merge_request).and_return(true)
        allow(DraftNote).to receive(:bulk_insert_and_keep_commits!)
        allow(DraftNotes::PublishService).to receive_message_chain(:new, :execute).and_return({ status: :success })
      end

      it 'tracks comment posting event with correct count' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('post_comment_duo_code_review_on_diff', additional_properties: { value: 3 })
        execute
      end

      it 'does not track no issues event when comments exist' do
        expect(service).not_to receive(:track_review_merge_request_event)
          .with('find_no_issues_duo_code_review_after_review')
        execute
      end
    end

    context 'when no draft notes are created' do
      let(:process_result) do
        ServiceResponse.success(
          message: 'No comments',
          payload: { draft_notes: [] }
        )
      end

      let(:process_service) do
        instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
      end

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_return(process_service)
      end

      it 'tracks no issues found event' do
        expect(service).to receive(:track_review_merge_request_event)
          .with('find_no_issues_duo_code_review_after_review')
        execute
      end

      it 'does not track comment posting event' do
        expect(service).not_to receive(:track_review_merge_request_event)
          .with('post_comment_duo_code_review_on_diff', anything)
        execute
      end
    end

    context 'when the real ProcessCommentsService finds no issues' do
      let(:review_output) { { findings: [], summary: 'Looks good' }.to_json }

      it 'tracks the no issues event exactly once' do
        expect { execute }
          .to trigger_internal_events('find_no_issues_duo_code_review_after_review')
          .with(user: user, project: project)
          .once
      end
    end

    context 'when StandardError occurs' do
      let(:error) { StandardError.new('Unexpected error') }

      before do
        allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService)
          .to receive(:new).and_raise(error)

        allow(service).to receive(:track_review_merge_request_exception)
        allow(service).to receive(:track_review_merge_request_event)
      end

      it 'tracks both exception and error event' do
        expect(service).to receive(:track_review_merge_request_exception).with(error)
        expect(service).to receive(:track_review_merge_request_event)
          .with('encounter_duo_code_review_error_during_review')
        execute
      end
    end
  end

  describe 'linking created notes to the workflow' do
    subject(:execute) { service.execute }

    let_it_be(:workflow) do
      create(:duo_workflows_workflow, project: project, user: user,
        workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference,
        flow_metadata_json: { flow_id: 'standard_code_review' }.to_json)
    end

    let(:workflow_id) { workflow.id }
    let(:progress_note) { create(:note, noteable: merge_request, project: project) }
    let(:summary) { 'Review summary' }
    let(:draft_notes) do
      [
        build(:draft_note, merge_request: merge_request, author: review_bot, note: 'First comment'),
        build(:draft_note, merge_request: merge_request, author: review_bot, note: 'Second comment')
      ]
    end

    let(:process_result) { ServiceResponse.success(message: summary, payload: { draft_notes: draft_notes }) }
    let(:process_service) do
      instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
    end

    let(:linked_notes) { Ai::DuoWorkflows::WorkflowNote.where(workflow: workflow).link_type_created.map(&:note) }

    before_all do
      project.add_developer(user)
    end

    before do
      allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService).to receive(:new).and_return(process_service)
      allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
      stub_ee_application_setting(duo_features_enabled: true)
      allow(user).to receive(:allowed_to_use?).with(:duo_agent_platform, anything).and_return(true)
    end

    it 'links the published review notes, including the summary note, to the workflow' do
      expect(execute).to be_success

      expect(linked_notes.map(&:note)).to contain_exactly('First comment', 'Second comment', summary)
      expect(linked_notes.map(&:author)).to all(eq(review_bot))
    end

    context 'when there are no draft notes' do
      let(:draft_notes) { [] }

      it 'links the progress update note' do
        execute

        expect(linked_notes.map(&:note)).to contain_exactly(summary)
      end
    end

    context 'when the published review cannot be found' do
      before do
        allow_next_instance_of(DraftNotes::PublishService) do |service|
          allow(service).to receive(:execute).and_return({ status: :success, review_id: non_existing_record_id })
        end
      end

      it 'does not link any notes' do
        expect { execute }.not_to change { Ai::DuoWorkflows::WorkflowNote.count }
      end
    end

    context 'when the progress update note fails to save' do
      let(:draft_notes) { [] }

      before do
        allow_next_instance_of(::Notes::CreateService) do |service|
          allow(service).to receive(:execute).and_return(build(:note, noteable: merge_request, project: project))
        end
      end

      it 'does not link the unsaved note' do
        expect { execute }.not_to change { Ai::DuoWorkflows::WorkflowNote.count }
      end
    end

    context 'when the review posts classified findings' do
      let(:finding) do
        Ai::DuoWorkflows::CodeReview::FindingsParser::Comment.new(
          { 'severity' => 'major', 'category' => 'bug', 'confidence' => 8 }, 'First comment', nil
        )
      end

      let(:process_result) do
        ServiceResponse.success(
          message: summary,
          payload: { draft_notes: draft_notes, comments_by_draft_note: { draft_notes.first => finding } }
        )
      end

      let(:stored_findings) { Ai::DuoWorkflows::CodeReview::Finding.where(merge_request: merge_request) }

      it 'stores the classification of the published note' do
        execute

        expect(stored_findings.sole).to have_attributes(
          note_id: merge_request.notes.find_by(note: 'First comment').id,
          workflow_id: workflow.id,
          severity: 'major',
          category: 'bug'
        )
      end
    end

    shared_examples 'does not link notes' do
      it 'publishes the notes without linking them' do
        expect(execute).to be_success

        expect(merge_request.notes.where(note: ['First comment', 'Second comment', summary]).count).to eq(3)
        expect(Ai::DuoWorkflows::WorkflowNote.count).to eq(0)
      end
    end

    context 'when the user did not start the workflow' do
      let(:workflow_id) do
        create(:duo_workflows_workflow, project: project, user: create(:user),
          workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference).id
      end

      it_behaves_like 'does not link notes'
    end

    context 'when the workflow belongs to another project' do
      let(:workflow_id) do
        create(:duo_workflows_workflow, user: user,
          workflow_definition: Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference).id
      end

      it_behaves_like 'does not link notes'
    end

    context 'when the workflow is not a code review session' do
      let(:workflow_id) { create(:duo_workflows_workflow, project: project, user: user).id }

      it_behaves_like 'does not link notes'
    end

    context 'when the workflow does not exist' do
      let(:workflow_id) { non_existing_record_id }

      it_behaves_like 'does not link notes'
    end
  end

  describe 'quick actions in review content' do
    subject(:execute) { service.execute }

    let(:progress_note) { create(:note, noteable: merge_request, project: project) }
    let(:comment) { "Looks good.\n/approve\n/merge" }
    let(:summary) { "Summary.\n/approve\n/merge" }
    let(:draft_notes) { [build(:draft_note, merge_request: merge_request, author: review_bot, note: comment)] }
    let(:process_result) { ServiceResponse.success(message: summary, payload: { draft_notes: draft_notes }) }
    let(:process_service) do
      instance_double(Ai::DuoWorkflows::CodeReview::ProcessCommentsService, execute: process_result)
    end

    before_all do
      project.add_developer(user)
    end

    before do
      allow(Ai::DuoWorkflows::CodeReview::ProcessCommentsService).to receive(:new).and_return(process_service)
    end

    it 'posts the commands as literal text without running them' do
      expect(execute).to be_success

      expect(merge_request.notes.user.authored_by(review_bot).pluck(:note)).to contain_exactly(comment, summary)
      expect(merge_request.notes.system).to be_empty
      expect(merge_request.reviewers.reload).not_to include(review_bot)
      expect(merge_request.approved_by_users.reload).not_to include(review_bot)
    end
  end
end
