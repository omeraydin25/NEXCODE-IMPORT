# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::Ai::DuoWorkflows::UpdateWorkflowStatusService, feature_category: :duo_agent_platform do
  describe '#execute' do
    subject(:result) { described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute }

    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:user) { create(:user, maintainer_of: project) }
    let_it_be(:another_user) { create(:user) }
    let(:workflow_initial_status_enum) { 1 }
    let(:flow) { ::Ai::Catalog::FoundationalFlow.workplan_v1 }

    let(:duo_workflow) do
      create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum)
    end

    let(:chat_workflow) do
      create(:duo_workflows_workflow, :agentic_chat, project: project, user: user, status: workflow_initial_status_enum)
    end

    let(:workflow) { duo_workflow }

    context "when duo workflow is not available" do
      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(false)
      end

      it "returns not found", :aggregate_failures do
        result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not update workflow")
        expect(result[:reason]).to eq(:unauthorized)
        expect(workflow.reload.human_status_name).to eq("running")
      end

      context "when the caller skips authorization" do
        { 'drop' => 'failed', 'stop' => 'stopped' }.each do |event, expected_status|
          it "can #{event} the workflow", :aggregate_failures do
            result = described_class.new(workflow: workflow, current_user: user, status_event: event,
              skip_authorization: true).execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq(expected_status)
          end

          it "records the system, not the user, as the author of the #{event} audit event" do
            expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
              hash_including(author: described_class::SYSTEM_AUTHOR, target: workflow)
            )

            described_class.new(workflow: workflow, current_user: user, status_event: event,
              skip_authorization: true).execute
          end
        end

        it "cannot end a workflow on behalf of another user", :aggregate_failures do
          result = described_class.new(workflow: workflow, current_user: another_user, status_event: "drop",
            skip_authorization: true).execute

          expect(result[:reason]).to eq(:unauthorized)
          expect(workflow.reload.human_status_name).to eq("running")
        end

        it "still cannot finish the workflow" do
          result = described_class.new(workflow: workflow, current_user: user, status_event: "finish",
            skip_authorization: true).execute

          expect(result[:reason]).to eq(:unauthorized)
        end
      end

      %w[drop stop].each do |event|
        it "still refuses #{event} without skip_authorization", :aggregate_failures do
          result = described_class.new(workflow: workflow, current_user: user, status_event: event).execute

          expect(result[:reason]).to eq(:unauthorized)
          expect(workflow.reload.human_status_name).to eq("running")
        end
      end
    end

    context "when duo workflow is available" do
      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        allow(user).to receive(:allowed_to_use?).and_return(true)
      end

      it "finishes the workflow when publishing the status change fails", :aggregate_failures do
        error = StandardError.new('publish failed')
        allow(GraphqlTriggers).to receive(:workflow_events_updated).and_raise(error)
        allow(Gitlab::ErrorTracking).to receive(:track_exception)

        result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute

        expect(result[:status]).to eq(:success)
        expect(workflow.reload.human_status_name).to eq("finished")
        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(error, workflow_id: workflow.id)
      end

      it "can finish a workflow", :aggregate_failures do
        time = 3.days.ago
        ts = time.change(nsec: (time.nsec / 1000) * 1000)
        checkpoint = create(:duo_workflows_checkpoint, workflow: workflow, created_at: ts, project: workflow.project)
        expect(GraphqlTriggers).to receive(:workflow_events_updated).with(checkpoint).and_return(1)

        expect do
          result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
          expect(result[:status]).to eq(:success)
          expect(result[:message]).to eq("Workflow status updated")
        end.to trigger_internal_events("agent_platform_session_finished")
                           .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                             user: workflow.user,
                             project: workflow.project,
                             additional_properties: {
                               label: workflow.workflow_definition,
                               value: workflow.id,
                               property: "ide"
                             })

        expect(workflow.reload.human_status_name).to eq("finished")
      end

      it 'publishes the workflow when it has no checkpoint yet' do
        expect(GraphqlTriggers).to receive(:workflow_events_updated).with(workflow)

        expect(result[:status]).to eq(:success)
      end

      context 'when the workflow is triggered by verification' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
            trigger_source: :verification)
        end

        it 'includes verification_run in the internal event additional_properties' do
          expect do
            described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
          end.to trigger_internal_events("agent_platform_session_finished")
                   .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                     user: workflow.user,
                     project: workflow.project,
                     additional_properties: {
                       label: workflow.workflow_definition,
                       value: workflow.id,
                       property: "ide",
                       verification_run: "true"
                     })
        end
      end

      context 'when the session reconstructs checkpoints from blobs' do
        let(:workflow) do
          create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
            incremental_checkpoints_enabled: true)
        end

        it 'triggers the subscription with the latest checkpoint header' do
          create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-1')
          latest = create(:duo_workflows_checkpoint_header, workflow: workflow, thread_ts: 'ts-2')

          # Composite primary key: compare the scalar id, not the record.
          expect(GraphqlTriggers).to receive(:workflow_events_updated) do |header|
            expect(header.id.first).to eq(latest.id.first)
          end

          expect(result[:status]).to eq(:success)
        end

        it 'publishes the workflow when only a legacy checkpoint row exists' do
          create(:duo_workflows_checkpoint, workflow: workflow, project: project)

          expect(GraphqlTriggers).to receive(:workflow_events_updated).with(workflow)

          expect(result[:status]).to eq(:success)
        end
      end

      it 'creates an audit event when finishing a workflow' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: 'duo_session_finished',
            author: user,
            scope: project,
            target: workflow,
            message: 'Completed Duo session'
          )
        )

        described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
      end

      context 'when audit event creation fails for finish event' do
        let(:audit_error) { StandardError.new('Audit service unavailable') }

        before do
          allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(audit_error)
        end

        it 'tracks the exception and workflow update continues successfully' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            audit_error,
            hash_including(workflow_id: workflow.id)
          )

          result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute

          expect(result[:status]).to eq(:success)
          expect(workflow.reload.human_status_name).to eq("finished")
        end
      end

      context 'when the workflow is linked to a work item' do
        let_it_be(:work_item) { create(:work_item, project: project) }

        let(:duo_workflow) do
          create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
            issue_id: work_item.id,
            workflow_definition: flow.reference)
        end

        it 'triggers a work item update when the workflow reaches a terminal status' do
          expect(GraphqlTriggers).to receive(:work_item_updated).with(work_item)

          described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
        end

        it 'triggers a work item update even when the new status is not terminal' do
          expect(GraphqlTriggers).to receive(:work_item_updated).with(work_item)

          described_class.new(workflow: workflow, current_user: user, status_event: "pause").execute
        end

        context 'when workplan is disabled' do
          before do
            stub_feature_flags(workplan: false)
          end

          it 'does not trigger a work item update' do
            expect(GraphqlTriggers).not_to receive(:work_item_updated)

            described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
          end
        end

        context 'when workplan is enabled for the root group only' do
          before do
            stub_feature_flags(workplan: group)
          end

          it 'triggers a work item update' do
            expect(GraphqlTriggers).to receive(:work_item_updated).with(work_item)

            described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
          end
        end

        context 'when workplan is enabled for the project only' do
          before do
            stub_feature_flags(workplan: project)
          end

          it 'does not trigger a work item update' do
            expect(GraphqlTriggers).not_to receive(:work_item_updated)

            described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
          end
        end

        context 'when the workflow is not a workplan flow' do
          let(:duo_workflow) do
            create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
              issue_id: work_item.id, workflow_definition: 'software_development')
          end

          it 'does not trigger a work item update, even with the feature flag enabled' do
            expect(GraphqlTriggers).not_to receive(:work_item_updated)

            described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
          end
        end
      end

      context 'when the workflow is not linked to a work item' do
        it 'does not trigger a work item update' do
          expect(GraphqlTriggers).not_to receive(:work_item_updated)

          described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
        end
      end

      it "sets summary when dropping a workflow with a summary", :aggregate_failures do
        result = described_class.new(
          workflow: workflow, current_user: user, status_event: "drop", summary: "Error during Session: script_failure"
        ).execute

        expect(result[:status]).to eq(:success)
        expect(workflow.reload.summary).to eq("Error during Session: script_failure")
        expect(workflow.reload.human_status_name).to eq("failed")
      end

      it "records drop_reason when dropping a workflow", :aggregate_failures do
        result = described_class.new(
          workflow: workflow, current_user: user, status_event: "drop", drop_reason: 'job_failed'
        ).execute

        expect(result[:status]).to eq(:success)
        expect(workflow.reload.drop_reason).to eq("job_failed")
      end

      it "passes the workflow to the failure system note", :aggregate_failures do
        noteable = instance_double(MergeRequest, project: project)
        service_account = build_stubbed(:user)
        allow(workflow).to receive_messages(
          noteable: noteable, suppress_agent_session_note?: false, service_account: service_account
        )

        expect(SystemNoteService).to receive(:agent_session_failed).with(
          noteable, project, workflow, service_account
        )

        described_class.new(workflow: workflow, current_user: user, status_event: "drop").execute
      end

      it "can drop a workflow", :aggregate_failures do
        expect do
          result = described_class.new(workflow: workflow, current_user: user, status_event: "drop").execute

          expect(result[:status]).to eq(:success)
          expect(result[:message]).to eq("Workflow status updated")
        end.to trigger_internal_events("agent_platform_session_dropped")
                             .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                               user: workflow.user,
                               project: workflow.project,
                               additional_properties: {
                                 label: workflow.workflow_definition,
                                 value: workflow.id,
                                 property: "ide"
                               })

        expect(workflow.reload.human_status_name).to eq("failed")
      end

      it 'creates an audit event when dropping a workflow' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(
            name: 'duo_session_failed',
            author: user,
            scope: project,
            target: workflow,
            message: 'Duo session failed'
          )
        )

        described_class.new(workflow: workflow, current_user: user, status_event: "drop").execute
      end

      context 'when audit event creation fails for drop event' do
        let(:audit_error) { StandardError.new('Audit service unavailable') }

        before do
          allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(audit_error)
        end

        it 'tracks the exception and workflow update continues successfully' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            audit_error,
            hash_including(workflow_id: workflow.id)
          )

          result = described_class.new(workflow: workflow, current_user: user, status_event: "drop").execute

          expect(result[:status]).to eq(:success)
          expect(workflow.reload.human_status_name).to eq("failed")
        end
      end

      it "can pause a workflow", :aggregate_failures do
        result = described_class.new(workflow: workflow, current_user: user, status_event: "pause").execute

        expect(result[:status]).to eq(:success)
        expect(result[:message]).to eq("Workflow status updated")
        expect(workflow.reload.human_status_name).to eq("paused")
      end

      context "when workflow is not from a pipeline" do
        before do
          allow(workflow).to receive(:from_pipeline?).and_return(false)
        end

        it "does not send any notifications on require_input" do
          expect(::Notify).not_to receive(:duo_workflow_input_required_email)
          expect(::TodoService).not_to receive(:new)

          described_class.new(workflow: workflow, current_user: user, status_event: "require_input").execute
        end
      end

      context "when workflow is from a pipeline" do
        before do
          allow(workflow).to receive(:from_pipeline?).and_return(true)
        end

        context "when requiring input" do
          let(:mailer) { instance_double(ActionMailer::MessageDelivery, deliver_later: true) }
          let(:todo_service) { instance_double(::TodoService, duo_workflow_input_required: nil) }

          before do
            allow(::TodoService).to receive(:new).and_return(todo_service)
          end

          it "transitions to input_required, creates a todo, and enqueues an email to the initiator" do
            expect(todo_service).to receive(:duo_workflow_input_required).with(workflow)
            expect(::Notify).to receive(:duo_workflow_input_required_email)
              .with(workflow.user_id, workflow.id).and_return(mailer)
            expect(mailer).to receive(:deliver_later)

            result = described_class.new(workflow: workflow, current_user: user, status_event: "require_input").execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("input required")
          end

          it "still succeeds when the mailer enqueue raises" do
            allow(todo_service).to receive(:duo_workflow_input_required)
            error = StandardError.new("mailer down")
            expect(::Notify).to receive(:duo_workflow_input_required_email).and_raise(error)
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              error, hash_including(workflow_id: workflow.id)
            )

            result = described_class.new(workflow: workflow, current_user: user, status_event: "require_input").execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("input required")
          end
        end

        context "when resolving a pending input todo" do
          let(:todo_service) { instance_double(::TodoService, resolve_duo_workflow_input_required_todo: nil) }

          before do
            allow(::TodoService).to receive(:new).and_return(todo_service)
            workflow.require_input
          end

          %w[resume stop drop].each do |event|
            it "resolves the todo on #{event} but doesn't send emails" do
              expect(todo_service).to receive(:resolve_duo_workflow_input_required_todo).with(workflow)
              expect(::Notify).not_to receive(:duo_workflow_input_required_email)

              described_class.new(workflow: workflow, current_user: user, status_event: event).execute
            end
          end
        end
      end

      context "when stopping workflow" do
        it "can stop a workflow and enqueues pipeline cancellation async", :aggregate_failures do
          expect(Ai::DuoWorkflows::CancelAssociatedPipelinesWorker).to receive(:perform_async)
            .with(workflow.id, user.id)

          expect do
            result = described_class.new(workflow: workflow, current_user: user, status_event: "stop").execute

            expect(result[:status]).to eq(:success)
            expect(result[:message]).to eq("Workflow status updated")
          end.to trigger_internal_events("agent_platform_session_stopped")
                                 .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                                   user: workflow.user,
                                   project: workflow.project,
                                   additional_properties: {
                                     label: workflow.workflow_definition,
                                     value: workflow.id,
                                     property: "ide"
                                   })

          expect(workflow.reload.human_status_name).to eq("stopped")
        end

        it 'creates an audit event when stopping a workflow' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
            hash_including(
              name: 'duo_session_stopped',
              author: user,
              scope: project,
              target: workflow,
              message: 'Duo session stopped'
            )
          )

          described_class.new(workflow: workflow, current_user: user, status_event: "stop").execute
        end

        context 'when the session has a queued mailbox message' do
          let!(:message) { create(:duo_workflows_event, :mailbox_message, workflow: workflow, project: project) }

          subject(:stop) do
            described_class.new(workflow: workflow, current_user: user, status_event: 'stop').execute
          end

          it 'returns the message with the status change', :aggregate_failures do
            expect(stop).to be_success

            expect(workflow.reload).to be_stopped
            expect(message.reload).to be_returned
          end

          it 'makes a later checkpoint save that names the message answer a conflict', :aggregate_failures do
            allow(GraphqlTriggers).to receive(:workflow_events_updated)
            stop

            result = ::Ai::DuoWorkflows::CreateCheckpointService.new(
              workflow: workflow,
              params: { thread_ts: Gitlab::Utils.uuid_v7, parent_ts: Gitlab::Utils.uuid_v7, checkpoint: { 'v' => 1 },
                        metadata: { 'step' => 1 }, consumed_message_ids: [message.correlation_id] }
            ).execute

            expect(result.http_status).to eq(:conflict)
            expect(workflow.checkpoints.count + workflow.checkpoint_headers.count).to eq(0)
          end

          [ActiveRecord::LockWaitTimeout, ActiveRecord::QueryCanceled, ActiveRecord::Deadlocked].each do |error|
            context "when the database answers #{error.name.demodulize} for the messages" do
              before do
                allow(::Ai::DuoWorkflows::Event).to receive(:queued_mailbox_messages).and_raise(error)
              end

              it 'answers service unavailable and changes only the pipeline cancel', :aggregate_failures do
                expect(::Gitlab::ErrorTracking).to receive(:track_exception)
                  .with(instance_of(error), workflow_id: workflow.id)
                expect(::Gitlab::Audit::Auditor).not_to receive(:audit)
                expect(::Ai::DuoWorkflows::CancelAssociatedPipelinesWorker).to receive(:perform_async)
                  .with(workflow.id, user.id)

                expect(stop).to be_error
                expect(stop.reason).to eq(:service_unavailable)
                expect(stop.message).to eq(described_class::DATABASE_BUSY_ERROR)
                expect(workflow.reload).to be_running
                expect(message.reload).to be_queued
              end
            end
          end

          it 'lets a database error in the status write of a stop through' do
            allow(workflow).to receive(:fire_status_event).and_raise(ActiveRecord::QueryCanceled)

            expect { stop }.to raise_error(ActiveRecord::QueryCanceled)
          end

          it 'lets a database error of another status change through' do
            allow(workflow).to receive(:fire_status_event).and_raise(ActiveRecord::LockWaitTimeout)

            expect do
              described_class.new(workflow: workflow, current_user: user, status_event: 'finish').execute
            end.to raise_error(ActiveRecord::LockWaitTimeout)
          end
        end

        context 'when audit event creation fails for stop event' do
          let(:audit_error) { StandardError.new('Audit service unavailable') }

          before do
            allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(audit_error)
          end

          it 'tracks the exception and workflow update continues successfully' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              audit_error,
              hash_including(workflow_id: workflow.id)
            )

            result = described_class.new(workflow: workflow, current_user: user, status_event: "stop").execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("stopped")
          end
        end

        context "when the user lacks update_duo_workflow but can stop the code review flow" do
          let_it_be(:other_maintainer) { create(:user, maintainer_of: project) }
          let_it_be(:merge_request) { create(:merge_request, source_project: project) }

          let(:workflow) do
            create(:duo_workflows_workflow, project: project, user: user, merge_request: merge_request,
              workflow_definition: ::Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference,
              status: workflow_initial_status_enum)
          end

          it "allows the user to stop the workflow", :aggregate_failures do
            result = described_class.new(workflow: workflow, current_user: other_maintainer, status_event: "stop")
              .execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("stopped")
          end

          it "does not allow the user to send a non-stop event", :aggregate_failures do
            result = described_class.new(workflow: workflow, current_user: other_maintainer, status_event: "drop")
              .execute

            expect(result[:status]).to eq(:error)
            expect(result[:message]).to eq("Can not update workflow")
            expect(result[:reason]).to eq(:unauthorized)
            expect(workflow.reload.human_status_name).to eq("running")
          end
        end
      end

      it "can retry a running workflow", :aggregate_failures do
        result = described_class.new(workflow: workflow, current_user: user, status_event: "retry").execute

        expect(result[:status]).to eq(:success)
        expect(result[:message]).to eq("Workflow already in status running")
        expect(workflow.reload.human_status_name).to eq("running")
      end

      context "when initial status is paused" do
        let(:workflow_initial_status_enum) { 2 } # status paused

        it "can resume a workflow", :aggregate_failures do
          expect do
            result = described_class.new(workflow: workflow, current_user: user, status_event: "resume").execute

            expect(result[:status]).to eq(:success)
            expect(result[:message]).to eq("Workflow status updated")
          end.to trigger_internal_events("agent_platform_session_resumed")
                  .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                    user: workflow.user,
                    project: workflow.project,
                    additional_properties: {
                      label: workflow.workflow_definition,
                      value: workflow.id,
                      property: "ide"
                    })
          expect(workflow.reload.human_status_name).to eq("running")
        end

        it 'creates an audit event when resuming a workflow' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
            hash_including(
              name: 'duo_session_resumed',
              author: user,
              scope: project,
              target: workflow,
              message: 'Resumed Duo session'
            )
          )

          described_class.new(workflow: workflow, current_user: user, status_event: "resume").execute
        end

        context 'when audit event creation fails for resume event' do
          let(:audit_error) { StandardError.new('Audit service unavailable') }

          before do
            allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(audit_error)
          end

          it 'tracks the exception and workflow update continues successfully' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              audit_error,
              hash_including(workflow_id: workflow.id)
            )

            result = described_class.new(workflow: workflow, current_user: user, status_event: "resume").execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("running")
          end
        end
      end

      context "when initial status is created" do
        let(:workflow_initial_status_enum) { 0 } # status created

        it "can start a workflow", :aggregate_failures do
          expect do
            result = described_class.new(workflow: workflow, current_user: user, status_event: "start").execute

            expect(result[:status]).to eq(:success)
            expect(result[:message]).to eq("Workflow status updated")
          end.to trigger_internal_events("agent_platform_session_started")
                             .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                               user: workflow.user,
                               project: workflow.project,
                               additional_properties: {
                                 label: workflow.workflow_definition,
                                 value: workflow.id,
                                 property: "ide"
                               })

          expect(workflow.reload.human_status_name).to eq("running")
        end

        context "when the session is executed in CI" do
          let(:workflow) do
            create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
              environment: :ambient, image: nil)
          end

          let(:base_properties) do
            { label: workflow.workflow_definition, value: workflow.id, property: "ambient" }
          end

          let(:expected_properties) do
            base_properties.merge(
              image_source: 'default',
              custom_setup_script: 'false',
              custom_network_policy: 'false'
            )
          end

          let(:config_attributes) { { default_image: nil, setup_script: nil, network_policy: nil } }

          before do
            allow_next_instance_of(::Gitlab::DuoAgentPlatform::Config) do |config|
              allow(config).to receive_messages(**config_attributes)
            end
          end

          shared_examples 'a session start event' do
            it 'reports how the session was customized' do
              expect do
                described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
              end.to trigger_internal_events("agent_platform_session_started")
                       .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                         user: workflow.user,
                         project: workflow.project,
                         additional_properties: expected_properties)
            end
          end

          it_behaves_like 'a session start event'

          context "when the project customizes the session through agent-config" do
            let(:config_attributes) do
              {
                default_image: 'registry.example.com/custom-image:latest',
                setup_script: ['bundle install'],
                network_policy: { 'allowed_domains' => ['example.com'] }
              }
            end

            let(:expected_properties) do
              super().merge(
                image_source: 'agent_config',
                custom_setup_script: 'true',
                custom_network_policy: 'true'
              )
            end

            it_behaves_like 'a session start event'

            context "when the flow declares coding_environment none" do
              let(:workflow) do
                create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
                  environment: :ambient, image: nil, workflow_definition: 'recommend_reviewers/v1')
              end

              it_behaves_like 'a session start event'
            end
          end

          # Config#network_policy adds empty allowed_domains/denied_domains whenever the key is
          # present, so these would report 'true' if the check were on the Hash rather than its
          # values.
          context "when agent-config declares a network_policy that restricts nothing" do
            let(:config_attributes) { super().merge(network_policy: {}) }

            it_behaves_like 'a session start event'

            context "when the domain lists are present but empty" do
              let(:config_attributes) do
                super().merge(network_policy: { 'allowed_domains' => [], 'denied_domains' => [] })
              end

              it_behaves_like 'a session start event'
            end
          end

          context "when agent-config opts into the recommended allowlist without naming domains" do
            let(:config_attributes) do
              super().merge(
                network_policy: {
                  'include_recommended_allowed' => true, 'allowed_domains' => [], 'denied_domains' => []
                }
              )
            end

            let(:expected_properties) { super().merge(custom_network_policy: 'true') }

            it_behaves_like 'a session start event'
          end

          context "when the image comes from the instance-wide setting" do
            let(:expected_properties) { super().merge(image_source: 'instance') }

            before do
              stub_application_setting(duo_workflows_default_image_registry: 'registry.example.com')
            end

            it_behaves_like 'a session start event'
          end

          context "when the image was given when the session was created" do
            let(:workflow) do
              create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
                environment: :ambient, image: 'registry.example.com/session-image:latest')
            end

            let(:expected_properties) { super().merge(image_source: 'session') }

            it_behaves_like 'a session start event'
          end

          context "when the status event is not a start" do
            it 'omits the properties, so a session is only described once' do
              expect do
                described_class.new(workflow: workflow, current_user: user, status_event: "stop").execute
              end.to trigger_internal_events("agent_platform_session_stopped")
                       .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                         user: workflow.user,
                         project: workflow.project,
                         additional_properties: base_properties)
            end
          end

          context "when the session job has not started yet" do
            let(:expected_properties) { super().merge(reference_repository: 'true') }

            before do
              pipeline = create(:ci_pipeline, project: project, user: user, source: :duo_workflow)
              create(:ci_build, :pending, pipeline: pipeline, project: project, user: user,
                yaml_variables: [{ key: 'DUO_WORKFLOW_REFERENCE_REPOSITORY_PATH', value: '/opt/duo/ref.git' }])
              workload = create(:ci_workload, pipeline: pipeline, project: project)
              create(:duo_workflows_workload, workflow: workflow, workload: workload, project: project)
            end

            it_behaves_like 'a session start event'
          end

          context "when the session job has started", :freeze_time do
            let(:pipeline) { create(:ci_pipeline, project: project, user: user, source: :duo_workflow) }
            let(:yaml_variables) { [{ key: 'GIT_STRATEGY', value: 'fetch' }] }
            let(:expected_properties) do
              super().merge(reference_repository: 'false', time_to_connect_seconds: 95)
            end

            before do
              create(:ci_build, :running, pipeline: pipeline, project: project, user: user,
                yaml_variables: yaml_variables, started_at: 95.seconds.ago)
              workload = create(:ci_workload, pipeline: pipeline, project: project)
              create(:duo_workflows_workload, workflow: workflow, workload: workload, project: project)
            end

            it_behaves_like 'a session start event'

            context "when the job clones using a reference repository" do
              let(:yaml_variables) do
                [
                  { key: 'GIT_STRATEGY', value: 'empty' },
                  { key: 'DUO_WORKFLOW_REFERENCE_REPOSITORY_PATH', value: '/opt/duo/ref.git' }
                ]
              end

              let(:expected_properties) { super().merge(reference_repository: 'true') }

              it_behaves_like 'a session start event'
            end

            context "when the status event is not a start" do
              it 'omits the startup properties' do
                expect do
                  described_class.new(workflow: workflow, current_user: user, status_event: "stop").execute
                end.to trigger_internal_events("agent_platform_session_stopped")
                         .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                           user: workflow.user,
                           project: workflow.project,
                           additional_properties: base_properties)
              end
            end

            context "when reading the job variables fails" do
              before do
                allow(::Gitlab::DuoWorkflow::GitStrategy).to receive(:reference_repository_workload?)
                  .and_raise(StandardError, 'boom')
              end

              let(:expected_properties) { super().except(:reference_repository) }

              it 'still reports the start and the time to connect' do
                expect(::Gitlab::ErrorTracking).to receive(:track_exception)
                  .with(instance_of(StandardError), workflow_id: workflow.id)

                expect do
                  described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
                end.to trigger_internal_events("agent_platform_session_started")
                         .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                           user: workflow.user,
                           project: workflow.project,
                           additional_properties: expected_properties)
              end
            end

            context "when reading when the job started fails" do
              before do
                allow_next_found_instance_of(Ci::Workloads::Workload) do |workload|
                  allow(workload).to receive(:started_at).and_raise(StandardError, 'boom')
                end
              end

              let(:expected_properties) { super().except(:time_to_connect_seconds) }

              it 'still reports the start without the time to connect' do
                expect(::Gitlab::ErrorTracking).to receive(:track_exception)
                  .with(instance_of(StandardError), workflow_id: workflow.id)

                expect do
                  described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
                end.to trigger_internal_events("agent_platform_session_started")
                         .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                           user: workflow.user,
                           project: workflow.project,
                           additional_properties: expected_properties)
              end
            end
          end

          context "when reading the agent config fails" do
            before do
              allow(::Gitlab::DuoAgentPlatform::Config).to receive(:new).and_raise(StandardError, 'gitaly is down')
            end

            it 'still starts the session and reports it without the properties', :aggregate_failures do
              expect(::Gitlab::ErrorTracking).to receive(:track_exception)
                .with(instance_of(StandardError), workflow_id: workflow.id)

              expect do
                response = described_class.new(workflow: workflow, current_user: user,
                  status_event: "start").execute

                expect(response[:status]).to eq(:success)
              end.to trigger_internal_events("agent_platform_session_started")
                       .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                         user: workflow.user,
                         project: workflow.project,
                         additional_properties: base_properties)

              expect(workflow.reload.human_status_name).to eq("running")
            end

            it 'still writes the audit event' do
              expect(::Gitlab::Audit::Auditor).to receive(:audit)
                .with(hash_including(name: 'duo_session_started'))

              described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
            end
          end
        end

        context "when the session did not run in CI" do
          shared_examples 'a session start event without agent-config properties' do
            it 'omits the properties rather than reporting them as uncustomized' do
              expect do
                described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
              end.to trigger_internal_events("agent_platform_session_started")
                       .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                         user: workflow.user,
                         project: workflow.project,
                         additional_properties: {
                           label: workflow.workflow_definition,
                           value: workflow.id,
                           property: workflow.environment
                         })
            end

            it 'does not read the agent config' do
              expect(::Gitlab::DuoAgentPlatform::Config).not_to receive(:new)

              described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
            end
          end

          context "when the session is client-executed" do
            let(:workflow) do
              create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
                environment: :ide)
            end

            it_behaves_like 'a session start event without agent-config properties'
          end
        end

        it 'creates an audit event when starting a workflow' do
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
            hash_including(
              name: 'duo_session_started',
              author: user,
              scope: project,
              target: workflow,
              message: 'Started Duo session'
            )
          )

          described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
        end

        context 'when the workflow was triggered by a verification run' do
          let(:workflow) do
            create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
              trigger_source: :verification)
          end

          it 'prefixes the audit event target_details' do
            expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
              hash_including(target_details: a_string_starting_with('[Verification Run] '))
            )

            described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
          end

          it 'includes verification_run in the audit event additional_details' do
            expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
              hash_including(additional_details: { verification_run: true })
            )

            described_class.new(workflow: workflow, current_user: user, status_event: "start").execute
          end
        end

        context 'when audit event creation fails' do
          let(:audit_error) { StandardError.new('Audit service unavailable') }

          before do
            allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(audit_error)
          end

          it 'tracks the exception when starting a workflow and workflow update continues successfully' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              audit_error,
              hash_including(workflow_id: workflow.id)
            )

            result = described_class.new(workflow: workflow, current_user: user, status_event: "start").execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("running")
          end
        end
      end

      context 'when transitioning to input_required' do
        let(:duo_workflow) do
          create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum,
            environment: "web")
        end

        it 'creates a todo for the workflow user' do
          expect do
            described_class.new(workflow: workflow, current_user: user, status_event: "require_input").execute
          end.to change {
            Todo.where(action: Todo::DUO_WORKFLOW_INPUT_REQUIRED, target: workflow, user: workflow.user).count
          }.by(1)
        end

        it 'tracks the session input required event' do
          expect do
            described_class.new(workflow: workflow, current_user: user, status_event: "require_input").execute
          end.to trigger_internal_events("agent_platform_session_input_required")
                  .with(category: "Ai::DuoWorkflows::UpdateWorkflowStatusService",
                    user: workflow.user,
                    project: workflow.project,
                    additional_properties: {
                      label: workflow.workflow_definition,
                      value: workflow.id,
                      property: "web"
                    })
        end

        context 'for chat workflows' do
          before do
            allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, chat_workflow).and_return(true)
          end

          it 'does not sync input required todo event' do
            expect(::TodoService).not_to receive(:new)
            described_class.new(workflow: chat_workflow, current_user: user, status_event: "require_input").execute
          end

          it 'does not track the session input required event' do
            expect do
              described_class.new(workflow: chat_workflow, current_user: user, status_event: "require_input").execute
            end.not_to trigger_internal_events("agent_platform_session_input_required")

            expect(chat_workflow.reload.human_status_name).to eq("input required")
          end
        end

        context 'for interactive Duo CLI workflows' do
          where(:source_type) { %i[duo_cli_interactive duo_cli_acp] }

          with_them do
            let(:cli_workflow) do
              create(:duo_workflows_workflow, :duo_cli,
                project: project, user: user, source_type: source_type, status: workflow_initial_status_enum)
            end

            it 'does not track the session input required event' do
              expect do
                described_class.new(workflow: cli_workflow, current_user: user, status_event: "require_input").execute
              end.not_to trigger_internal_events("agent_platform_session_input_required")

              expect(cli_workflow.reload.human_status_name).to eq("input required")
            end
          end
        end

        it 'does not call TodoService for status events unrelated to input_required' do
          expect(::TodoService).not_to receive(:new)
          described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
        end
      end

      context 'when transitioning to idle' do
        let(:duo_workflow) do
          create(:duo_workflows_workflow, :running, project: project, user: user, environment: "web")
        end

        subject(:execute) do
          described_class.new(workflow: workflow, current_user: user, status_event: "idle").execute
        end

        it 'moves the session to idle' do
          expect(execute[:status]).to eq(:success)
          expect(workflow.reload.status_name).to eq(:idle)
        end

        it 'creates no input required todo and sends no email' do
          expect(::Notify).not_to receive(:duo_workflow_input_required_email)

          expect { execute }.not_to change { Todo.where(action: Todo::DUO_WORKFLOW_INPUT_REQUIRED).count }
        end

        it 'resolves an open input required todo' do
          todo = create(:todo, :duo_workflow_input_required, user: workflow.user, author: workflow.user,
            target: workflow, project: project)

          execute

          expect(todo.reload).to be_done
        end
      end

      context 'when transitioning from input_required' do
        let(:duo_workflow) do
          create(:duo_workflows_workflow, :input_required, project: project, user: user, environment: "web")
        end

        where(:status_event) { %w[resume stop drop] }

        with_them do
          it 'resolves the input required todo' do
            todo = create(:todo, :duo_workflow_input_required, user: workflow.user, author: workflow.user,
              target: workflow, project: project)

            described_class.new(workflow: workflow, current_user: user, status_event: status_event).execute

            expect(todo.reload).to be_done
          end
        end

        context 'when workflow is not from pipeline' do
          before do
            allow(Ability).to receive(:allowed?).with(user, :update_duo_workflow, chat_workflow).and_return(true)
          end

          it 'does not sync input required todo on resume event' do
            expect(::TodoService).not_to receive(:new)
            described_class.new(workflow: chat_workflow, current_user: user, status_event: "resume").execute
          end
        end
      end

      it "does not update to not allowed status", :aggregate_failures do
        result = described_class.new(workflow: workflow, current_user: user, status_event: "another_event").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not update workflow status, unsupported event: another_event")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("running")
      end

      it "does not finish failed workflow", :aggregate_failures do
        workflow.drop

        result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not finish workflow that has status failed")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("failed")
      end

      it "does not stop failed workflow", :aggregate_failures do
        workflow.drop

        result = described_class.new(workflow: workflow, current_user: user, status_event: "stop").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not stop workflow that has status failed")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("failed")
      end

      it "retries failed workflow", :aggregate_failures do
        workflow.drop

        result = described_class.new(workflow: workflow, current_user: user, status_event: "retry").execute

        expect(result[:status]).to eq(:success)
        expect(result[:message]).to eq("Workflow status updated")
        expect(workflow.reload.human_status_name).to eq("running")
      end

      it "retries stopped workflow that is not from a pipeline", :aggregate_failures do
        workflow.stop

        result = described_class.new(workflow: workflow, current_user: user, status_event: "retry").execute

        expect(result[:status]).to eq(:success)
        expect(workflow.reload.human_status_name).to eq("running")
      end

      context "when a stopped workflow is from a pipeline" do
        let(:workflow) do
          create(:duo_workflows_workflow, :stopped, project: project, user: user, environment: :ambient)
        end

        it "does not retry the workflow", :aggregate_failures do
          expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

          result = nil
          expect do
            result = described_class.new(workflow: workflow, current_user: user, status_event: "retry").execute
          end.not_to change { Note.count }

          expect(result[:status]).to eq(:error)
          expect(result[:message]).to eq("Can not retry workflow that has status stopped")
          expect(result[:reason]).to eq(:bad_request)
          expect(workflow.reload.human_status_name).to eq("stopped")
        end
      end

      it "does not drop finished workflow", :aggregate_failures do
        workflow.finish

        result = described_class.new(workflow: workflow, current_user: user, status_event: "drop").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not drop workflow that has status finished")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("finished")
      end

      it "does not pause finished workflow", :aggregate_failures do
        workflow.finish

        result = described_class.new(workflow: workflow, current_user: user, status_event: "pause").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not pause workflow that has status finished")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("finished")
      end

      it "does not resume finished workflow", :aggregate_failures do
        workflow.finish

        result = described_class.new(workflow: workflow, current_user: user, status_event: "resume").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not resume workflow that has status finished")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("finished")
      end

      it "does not retry finished workflow", :aggregate_failures do
        workflow.finish

        result = described_class.new(workflow: workflow, current_user: user, status_event: "retry").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not retry workflow that has status finished")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("finished")
      end

      it "does not start failed workflow", :aggregate_failures do
        workflow.drop

        result = described_class.new(workflow: workflow, current_user: user, status_event: "start").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not start workflow that has status failed")
        expect(result[:reason]).to eq(:bad_request)
        expect(workflow.reload.human_status_name).to eq("failed")
      end

      it "does not allow user without permission to finish workflow", :aggregate_failures do
        result = described_class.new(workflow: workflow, current_user: another_user, status_event: "finish").execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to eq("Can not update workflow")
        expect(result[:reason]).to eq(:unauthorized)
        expect(workflow.reload.human_status_name).to eq("running")
      end

      it "allows updating to current status", :aggregate_failures do
        workflow.finish

        result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute

        expect(result[:status]).to eq(:success)
        expect(result[:message]).to eq("Workflow already in status finished")
        expect(workflow.reload.human_status_name).to eq("finished")
      end

      context "when duo_features_enabled settings is turned off" do
        before do
          project.project_setting.update!(duo_features_enabled: false)
        end

        after do
          project.project_setting.update!(duo_features_enabled: true)
        end

        it "returns not found", :aggregate_failures do
          result = described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute

          expect(result[:status]).to eq(:error)
          expect(result[:message]).to eq("Can not update workflow")
          expect(result[:reason]).to eq(:unauthorized)
          expect(workflow.reload.human_status_name).to eq("running")
        end
      end

      context 'on system note update' do
        let_it_be(:issue) { create(:issue, project: project) }
        let_it_be(:service_account_user) { create(:user, :service_account) }

        context 'when workflow is associated with an issue' do
          let(:workflow) do
            create(
              :duo_workflows_workflow,
              project: project,
              user: user,
              issue: issue,
              service_account: service_account_user,
              status: workflow_initial_status_enum
            )
          end

          context 'when finishing workflow' do
            it 'creates a completion system note on the issue authored by the user' do
              expect(SystemNoteService).to receive(:agent_session_completed).with(
                issue,
                project,
                workflow,
                user
              )

              described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "finish"
              ).execute
            end
          end

          context 'when agent_presence_note_author is disabled' do
            before do
              stub_feature_flags(agent_presence_note_author: false)
            end

            it 'authors the completion system note as the service account' do
              expect(SystemNoteService).to receive(:agent_session_completed).with(
                issue,
                project,
                workflow,
                service_account_user
              )

              described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "finish"
              ).execute
            end
          end

          context 'when dropping workflow' do
            it 'creates a failure system note on the issue' do
              expect(SystemNoteService).to receive(:agent_session_failed).with(
                issue,
                project,
                workflow,
                user
              )

              described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "drop"
              ).execute
            end
          end

          context 'when stopping workflow' do
            it 'creates a stopped system note on the issue, not a failed one' do
              expect(SystemNoteService).not_to receive(:agent_session_failed)
              expect(SystemNoteService).to receive(:agent_session_stopped).with(
                issue,
                project,
                workflow,
                user
              )

              described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "stop"
              ).execute
            end
          end

          context 'when pausing workflow' do
            it 'does not create a system note' do
              expect(SystemNoteService).not_to receive(:agent_session_completed)
              expect(SystemNoteService).not_to receive(:agent_session_failed)

              described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "pause"
              ).execute
            end
          end

          context 'when workflow has no service account' do
            let(:workflow) do
              create(
                :duo_workflows_workflow,
                project: project,
                user: user,
                issue: issue,
                status: workflow_initial_status_enum
              )
            end

            it 'calls SystemNoteService with nil author but does not create a note' do
              expect(SystemNoteService).to receive(:agent_session_completed).with(
                issue,
                project,
                workflow,
                nil
              ).and_call_original

              result = described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "finish"
              ).execute

              expect(result[:status]).to eq(:success)
              expect(issue.notes).to be_empty
            end
          end

          context 'when SystemNoteService raises an error' do
            before do
              allow(SystemNoteService).to receive(:agent_session_completed)
                .and_raise(StandardError, 'Note creation failed')
            end

            it 'tracks the exception and workflow update completes successfully' do
              expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
                instance_of(StandardError),
                hash_including(
                  workflow_id: workflow.id,
                  noteable_type: 'Issue',
                  noteable_id: issue.id
                )
              )

              result = described_class.new(
                workflow: workflow,
                current_user: user,
                status_event: "finish"
              ).execute

              expect(result[:status]).to eq(:success)
              expect(workflow.reload.human_status_name).to eq("finished")
            end
          end
        end

        context 'when workflow has no noteable association' do
          let(:workflow) do
            create(:duo_workflows_workflow, project: project, user: user, status: workflow_initial_status_enum)
          end

          it 'does not create a system note' do
            expect(SystemNoteService).not_to receive(:agent_session_completed)
            expect(SystemNoteService).not_to receive(:agent_session_failed)

            described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "finish"
            ).execute
          end
        end

        context 'when the flow opts out of the agent session note' do
          let_it_be(:merge_request) { create(:merge_request, source_project: project) }

          let(:workflow) do
            create(
              :duo_workflows_workflow,
              project: project,
              user: user,
              merge_request: merge_request,
              service_account: service_account_user,
              workflow_definition: ::Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference,
              status: workflow_initial_status_enum
            )
          end

          it 'does not create a completion or failure system note' do
            expect(SystemNoteService).not_to receive(:agent_session_completed)
            expect(SystemNoteService).not_to receive(:agent_session_failed)

            described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "finish"
            ).execute
          end
        end

        context 'when noteable does not have a project' do
          let(:workflow) do
            create(
              :duo_workflows_workflow,
              project: project,
              user: user,
              issue: issue,
              status: workflow_initial_status_enum
            )
          end

          before do
            allow(issue).to receive(:project).and_return(nil)
          end

          it 'does not create a system note' do
            expect(SystemNoteService).not_to receive(:agent_session_completed)
            expect(SystemNoteService).not_to receive(:agent_session_failed)

            described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "finish"
            ).execute
          end

          it 'still updates the workflow status successfully' do
            result = described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "finish"
            ).execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("finished")
          end
        end

        context 'when noteable project is not present' do
          let(:workflow) do
            create(
              :duo_workflows_workflow,
              project: project,
              user: user,
              issue: issue,
              status: workflow_initial_status_enum
            )
          end

          let(:empty_project) { instance_double(Project, present?: false) }

          before do
            allow(issue).to receive(:project).and_return(empty_project)
          end

          it 'does not create a system note' do
            expect(SystemNoteService).not_to receive(:agent_session_completed)
            expect(SystemNoteService).not_to receive(:agent_session_failed)

            described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "finish"
            ).execute
          end

          it 'still updates the workflow status successfully' do
            result = described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "finish"
            ).execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("finished")
          end
        end

        context 'when system note creation fails for drop event' do
          let(:workflow) do
            create(
              :duo_workflows_workflow,
              project: project,
              user: user,
              issue: issue,
              service_account: service_account_user,
              status: workflow_initial_status_enum
            )
          end

          before do
            allow(SystemNoteService).to receive(:agent_session_failed)
              .and_raise(StandardError, 'Failed note creation')
          end

          it 'tracks the exception but does not fail the workflow update' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              instance_of(StandardError),
              hash_including(
                workflow_id: workflow.id,
                noteable_type: 'Issue',
                noteable_id: issue.id
              )
            )

            result = described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "drop"
            ).execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("failed")
          end
        end

        context 'when system note creation fails for stop event' do
          let(:workflow) do
            create(
              :duo_workflows_workflow,
              project: project,
              user: user,
              issue: issue,
              service_account: service_account_user,
              status: workflow_initial_status_enum
            )
          end

          before do
            allow(SystemNoteService).to receive(:agent_session_stopped)
              .and_raise(StandardError, 'Failed note creation')
          end

          it 'tracks the exception but does not fail the workflow update' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              instance_of(StandardError),
              hash_including(
                workflow_id: workflow.id,
                noteable_type: 'Issue',
                noteable_id: issue.id
              )
            )

            result = described_class.new(
              workflow: workflow,
              current_user: user,
              status_event: "stop"
            ).execute

            expect(result[:status]).to eq(:success)
            expect(workflow.reload.human_status_name).to eq("stopped")
          end
        end
      end

      describe 'session artifact sync' do
        it 'enqueues the sync worker' do
          expect(Ai::DuoWorkflows::SyncSessionArtifactWorker).to receive(:enqueue).with(workflow)

          described_class.new(workflow: workflow, current_user: user, status_event: "finish").execute
        end
      end
    end
  end
end
