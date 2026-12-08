# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CodeReview::ReviewMergeRequestService, feature_category: :duo_agent_platform do
  subject(:service) { described_class.new(user: user, merge_request: merge_request) }

  let_it_be(:duo_code_review_bot) { create(:user, :duo_code_review_bot) }
  let_it_be(:project) { create(:project, :in_group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be_with_reload(:merge_request) do
    create(:merge_request, source_project: project, target_project: project) do |mr|
      mr.merge_request_reviewers.create!(reviewer: duo_code_review_bot)
    end
  end

  let_it_be_with_reload(:reviewer) { merge_request.find_reviewer(duo_code_review_bot) }

  shared_examples_for 'updates merge request status' do |status|
    it "updates the merge request status to #{status}" do
      expect { service.execute }.to change { reviewer.reload.state }.to(status)
    end
  end

  shared_examples_for 'adds an error note' do
    it 'posts an error comment to the merge request' do
      expect_next_instance_of(::Notes::CreateService) do |notes_service|
        expect(notes_service).to receive(:execute).and_call_original
      end

      service.execute

      merge_request.reload
      error_note = merge_request.notes.non_diff_notes.last
      expect(error_note.note).to eq(expected_error_message)
      expect(error_note.author).to eq(duo_code_review_bot)
    end
  end

  shared_examples_for 'tracks an exception for unknown failures' do
    it 'tracks failure as an error with reason' do
      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        expected_exception,
        {
          reason: expected_reason.to_s,
          unit_primitive: 'duo_agent_platform',
          merge_request_id: merge_request.id,
          merge_request_iid: merge_request.iid,
          project_id: merge_request.project_id,
          user_id: user.id
        }
      )

      service.execute
    end
  end

  shared_examples_for 'does not track an exception for known failures' do
    it 'does not track an exception for known failures' do
      expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

      service.execute
    end
  end

  describe '#execute' do
    before do
      allow(::Ai::DuoWorkflows::CreateAndStartWorkflowService)
        .to receive(:new)
        .with(
          container: merge_request.project,
          current_user: user,
          workflow_definition: ::Ai::Catalog::FoundationalFlow.code_review_v1,
          goal: merge_request.iid,
          source_branch: merge_request.source_branch,
          parent_workflow: nil,
          additional_context: nil
        ).and_return(
          instance_double(
            ::Ai::DuoWorkflows::CreateAndStartWorkflowService,
            execute: create_and_start_service_result
          )
        )
    end

    context 'when workflow starts successfully' do
      let(:workflow) do
        create(:duo_workflows_workflow, project: project, user: user)
      end

      let(:create_and_start_service_result) do
        ServiceResponse.success(payload: { workflow: workflow, workload_id: double })
      end

      include_examples 'updates merge request status', 'review_started'

      context 'when the bot approved an earlier review' do
        before do
          # ApprovalService is what sets the approval in production, and it moves the
          # reviewer to approved too. The factory alone leaves the state at unreviewed.
          ::MergeRequests::ApprovalService
            .new(project: project, current_user: duo_code_review_bot)
            .execute(merge_request)
        end

        it 'withdraws the approval so the review can start' do
          service.execute

          expect(merge_request.approved_by?(duo_code_review_bot)).to be(false)
          expect(reviewer.reload.state).to eq('review_started')
        end

        context 'when the approval cannot be withdrawn' do
          before do
            merge_request.mark_as_merged!
          end

          it 'does not start a review whose output could not be recorded' do
            expect(::Ai::DuoWorkflows::CodeReview::TimeoutWorker).not_to receive(:perform_in)

            expect(service.execute).to be_error
            expect(merge_request.approved_by?(duo_code_review_bot)).to be(true)
          end
        end
      end

      it 'schedules timeout cleanup job for 1 hour' do
        expect(::Ai::DuoWorkflows::CodeReview::TimeoutWorker)
          .to receive(:perform_in)
          .with(1.hour, merge_request.id)

        service.execute
      end

      it 'tracks review request event for author' do
        merge_request.update!(author: user)

        expect(service).to receive(:track_internal_event).with(
          'request_review_duo_code_review_on_mr_by_author',
          user: user,
          project: project,
          additional_properties: { property: merge_request.id.to_s, label: 'lite' }
        )

        service.execute
      end

      it 'tracks review request event for non-author' do
        other_user = create(:user, developer_of: project)
        merge_request.update!(author: other_user)

        expect(service).to receive(:track_internal_event).with(
          'request_review_duo_code_review_on_mr_by_non_author',
          user: user,
          project: project,
          additional_properties: { property: merge_request.id.to_s, label: 'lite' }
        )

        service.execute
      end

      it 'tracks the level that runs' do
        allow(::Ai::Catalog::FoundationalFlow::CodeReview::Definition).to receive(:standard_review?)
          .with(project, nil).and_return(true)

        expect { service.execute }.to trigger_internal_events('request_review_duo_code_review_on_mr_by_non_author')
          .with(
            user: user, project: project, additional_properties: { property: merge_request.id.to_s, label: 'standard' }
          )
      end
    end

    context 'when workflow fails to start' do
      context 'when code review flow is disabled' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Workflow not enabled for this project/namespace',
            reason: :flow_not_enabled
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.foundational_flow_not_enabled_error }
        end

        include_examples 'does not track an exception for known failures'

        it 'does not repair the service account' do
          expect(::Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker).not_to receive(:perform_async)

          service.execute
        end
      end

      context 'when the flow chain limit stops the review' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(message: 'workflow chain is too deep', reason: :trigger_depth_exceeded)
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.flow_chain_limit_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when code review flow is enabled but service account is not available',
        :clean_gitlab_redis_shared_state do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Could not resolve the service account for this flow',
            reason: :invalid_service_account
          )
        end

        let_it_be(:group_owner) { create(:user, owner_of: project.root_ancestor) }

        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?)
            .with(group_owner, :create_ai_foundational_flow_item_consumer, project.root_ancestor).and_return(true)
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.service_account_setup_started }
        end

        include_examples 'does not track an exception for known failures'

        context 'when the repair was already queued' do
          before do
            Gitlab::ExclusiveLease.new("duo_code_review_repair:#{project.root_ancestor.id}", timeout: 1.day.to_i)
              .try_obtain
          end

          include_examples 'adds an error note' do
            let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.missing_service_account_error }
          end
        end

        it 'repairs the service account once as an active owner of the top-level group' do
          expect(::Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
            .to receive(:perform_async).once.with(project.root_ancestor.id, group_owner.id)

          2.times { service.execute }
        end

        shared_examples 'does not repair the service account' do
          it 'posts the missing service account note' do
            expect(::Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker).not_to receive(:perform_async)

            service.execute

            expect(merge_request.notes.non_diff_notes.last.note)
              .to eq(::Gitlab::Duo::CodeReview::Messages.missing_service_account_error)
          end
        end

        context 'when no owner of the top-level group can repair it' do
          let_it_be(:group) { create(:group) }

          before do
            allow(merge_request.project).to receive(:root_ancestor).and_return(group)
          end

          it_behaves_like 'does not repair the service account'

          context 'with a blocked owner' do
            before_all { create(:user, :blocked, owner_of: group) }

            it_behaves_like 'does not repair the service account'
          end

          context 'with a service account owner' do
            before_all { create(:user, :service_account, owner_of: group) }

            it_behaves_like 'does not repair the service account'
          end

          context 'with an owner who cannot create the flow consumer' do
            let_it_be(:owner) { create(:user, owner_of: group) }

            before do
              allow(Ability).to receive(:allowed?)
                .with(owner, :create_ai_foundational_flow_item_consumer, group).and_return(false)
            end

            it_behaves_like 'does not repair the service account'
          end
        end

        context 'when the project is in a personal namespace' do
          before do
            allow(merge_request.project).to receive(:root_ancestor).and_return(create(:namespace))
          end

          it_behaves_like 'does not repair the service account'
        end
      end

      context 'when user has exceeded usage quota' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Usage quota exceeded',
            reason: :usage_quota_exceeded
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.usage_quota_exceeded_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when user does not have a default namespace set' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Namespace is required',
            reason: :namespace_missing
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.namespace_missing_error(user) }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when user does not have permission to create Duo workflow pipeline' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'forbidden to access duo workflow',
            reason: :cannot_create_workflow_pipeline
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) do
            ::Gitlab::Duo::CodeReview::Messages.insufficient_workload_permissions_error(user)
          end
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when CI workload fails to be created' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Error in creating workload',
            reason: :workload_failure
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.workload_creation_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when workflow workload association fails to persist' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Validation failed',
            reason: :workflow_workload_failure
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.workload_creation_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when the feature is unavailable for the user' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Can not execute workflow in CI',
            reason: :feature_unavailable
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.feature_unavailable_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when duo workflow token cannot be obtained' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Could not obtain Duo Workflow token',
            reason: :invalid_duo_workflow_token
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.invalid_token_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when oauth token cannot be obtained' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Could not obtain authentication token',
            reason: :invalid_oauth_token
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.invalid_token_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when the service account cannot be added to the project' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Failed to add service account as developer',
            reason: :service_account_error
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.missing_service_account_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'when source ref cannot be found' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Source ref not found',
            reason: :source_ref_not_found
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.source_ref_not_found_error }
        end

        include_examples 'does not track an exception for known failures'
      end

      context 'with a generic failure reason' do
        let(:create_and_start_service_result) do
          ServiceResponse.error(
            message: 'Something unexpected happened',
            reason: :unknown_reason
          )
        end

        include_examples 'updates merge request status', 'reviewed'

        include_examples 'adds an error note' do
          let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.could_not_start_workflow_error }
        end

        include_examples 'tracks an exception for unknown failures' do
          let(:expected_reason) { create_and_start_service_result.reason }
          let(:expected_exception) do
            Ai::DuoWorkflows::CodeReview::ReviewMergeRequestService::CouldNotStartWorkflowError.new(
              create_and_start_service_result.message
            )
          end
        end
      end
    end

    context 'when start workflow raises an exception' do
      let(:create_and_start_service_result) { -> { raise StandardError, 'Unexpected error' } }
      let(:exception) { StandardError.new('Unexpected error') }

      before do
        allow_next_instance_of(::Ai::DuoWorkflows::CreateAndStartWorkflowService) do |start_workflow|
          allow(start_workflow).to receive(:execute).and_raise(exception)
        end
      end

      include_examples 'updates merge request status', 'reviewed'

      include_examples 'adds an error note' do
        let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.exception_when_starting_workflow_error }
      end

      include_examples 'tracks an exception for unknown failures' do
        let(:expected_reason) { :exception }
        let(:expected_exception) { exception }
      end

      it 'returns error response' do
        result = service.execute

        expect(result.error?).to be(true)
        expect(result.message).to eq('Unexpected error')
      end

      it 'creates a todo for the merge request' do
        expect { service.execute }
          .to change { Todo.count }.by(1)

        todo = Todo.last
        expect(todo.action).to eq(Todo::REVIEW_SUBMITTED)
        expect(todo.author).to eq(duo_code_review_bot)
      end
    end

    context 'when an exception is raised after starting the workflow' do
      let(:workflow) do
        create(:duo_workflows_workflow, project: project, user: user)
      end

      let(:create_and_start_service_result) do
        ServiceResponse.success(payload: { workflow: workflow, workload_id: double })
      end

      let(:exception) { StandardError.new('Something went wrong') }

      before do
        allow(::Ai::DuoWorkflows::CodeReview::TimeoutWorker)
          .to receive(:perform_in)
          .and_raise(exception)
      end

      include_examples 'updates merge request status', 'reviewed'

      include_examples 'adds an error note' do
        let(:expected_error_message) { ::Gitlab::Duo::CodeReview::Messages.exception_when_starting_workflow_error }
      end

      include_examples 'tracks an exception for unknown failures' do
        let(:expected_reason) { :exception }
        let(:expected_exception) { exception }
      end

      it 'cleans up the progress note' do
        progress_note = instance_double(::Note)

        expect_next_instance_of(::SystemNotes::MergeRequestsService) do |note_service|
          expect(note_service).to receive(:duo_code_review_started).and_return(progress_note)
        end

        expect(progress_note).to receive(:destroy)

        service.execute
      end
    end
  end

  context 'with a parent workflow' do
    subject(:service) do
      described_class.new(user: user, merge_request: merge_request, parent_workflow: parent_workflow)
    end

    let_it_be(:parent_workflow) { create(:duo_workflows_workflow, project: project, user: user) }

    it 'starts the review as a child of the parent workflow' do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).to receive(:new)
        .with(hash_including(parent_workflow: parent_workflow))
        .and_return(instance_double(::Ai::DuoWorkflows::CreateAndStartWorkflowService,
          execute: ServiceResponse.error(message: 'workflow chain is too deep', reason: :trigger_depth_exceeded)))

      service.execute
    end
  end

  context 'with a level' do
    using RSpec::Parameterized::TableSyntax

    subject(:service) { described_class.new(user: user, merge_request: merge_request, level: level) }

    where(:level, :sent_level) do
      'standard' | 'standard'
      'lite'     | 'lite'
    end

    with_them do
      it 'passes the level in code_review_context' do
        expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).to receive(:new)
          .with(hash_including(additional_context: [
            { 'Category' => 'code_review_context', 'Content' => Gitlab::Json.dump(depth: sent_level) }
          ]))
          .and_return(instance_double(::Ai::DuoWorkflows::CreateAndStartWorkflowService,
            execute: ServiceResponse.error(message: 'failed', reason: :start_workflow)))

        service.execute
      end
    end
  end

  context 'with an unknown level' do
    it 'raises an error' do
      expect { described_class.new(user: user, merge_request: merge_request, level: 'deeper') }
        .to raise_error(ArgumentError, 'Unknown code review level: deeper')
    end
  end
end
