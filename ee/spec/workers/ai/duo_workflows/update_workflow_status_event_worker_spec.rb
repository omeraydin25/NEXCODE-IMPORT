# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::UpdateWorkflowStatusEventWorker, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let_it_be_with_reload(:pipeline) { create(:ci_pipeline, project: project) }
  let_it_be(:workload) { create(:ci_workload, project: project, pipeline: pipeline) }
  let(:status) { 'finished' }
  let(:data) do
    { workload_id: workload.id, status: status }
  end

  let(:event) { Ci::Workloads::WorkloadFinishedEvent.new(data: data) }

  it_behaves_like 'subscribes to event'

  describe '#handle_event' do
    subject(:handle_event) { consume_event(subscriber: described_class, event: event) }

    context 'when workload cannot be found' do
      let(:data) do
        { workload_id: non_existing_record_id, status: status }
      end

      it 'does not call UpdateWorkflowStatusService or enqueue GenerateWorkflowSummaryWorker' do
        expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)
        expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).not_to receive(:perform_async)

        expect { handle_event }.not_to raise_error
      end
    end

    context 'when workload is found' do
      context 'when workflow cannot be found' do
        it 'does not call UpdateWorkflowStatusService or enqueue GenerateWorkflowSummaryWorker' do
          expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)
          expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).not_to receive(:perform_async)

          expect { handle_event }.not_to raise_error
        end
      end

      context 'when workflow is found' do
        let_it_be_with_reload(:workflow) { create(:duo_workflows_workflow, project: project) }

        before do
          create(:duo_workflows_workload, workflow: workflow, workload: workload, project: project)
          pipeline.update_columns(created_at: 3.minutes.ago, finished_at: Time.current, status: 'success')
        end

        context 'when workload status is failed' do
          let(:status) { 'failed' }

          it 'calls UpdateWorkflowStatusService with drop event' do
            expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).to receive(:new)
              .with(workflow: workflow, status_event: 'drop', current_user: workflow.user, summary: anything,
                drop_reason: 'job_failed', skip_authorization: true)
              .and_call_original

            handle_event
          end

          it 'ends the session as failed' do
            expect { handle_event }.to change { workflow.reload.status_name }.to(:failed)
          end

          context 'when the session rested at idle' do
            let!(:build) { create(:ci_build, :failed, pipeline: pipeline, failure_reason: :script_failure) }

            before do
              workflow.update!(status: status_enum(:idle))
            end

            it 'keeps the session idle and does not summarize it', :aggregate_failures do
              expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)
              expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).not_to receive(:perform_async)

              expect { handle_event }.not_to change { workflow.reload.status_name }
            end

            it 'tells the session page that the job ended' do
              expect(GraphqlTriggers).to receive(:workflow_events_updated).with(workflow)

              handle_event
            end

            it 'emits workload completion metrics' do
              allow(Gitlab::AppLogger).to receive(:warn)
              expect(Gitlab::AppLogger).to receive(:info)
                .with(hash_including(message: 'duo_workflow_workload_completed', workflow_id: workflow.id))

              handle_event
            end

            context 'when the job saved a checkpoint, so its turn ran and answered' do
              before do
                create(:duo_workflows_checkpoint, workflow: workflow, project: project,
                  created_at: workload.created_at + 1.minute)
              end

              it 'logs the failure as one after the turn' do
                expect(Gitlab::AppLogger).to receive(:warn).with(
                  message: 'duo_workflow_job_failed_after_rest', workflow_id: workflow.id, workload_id: workload.id,
                  failure_reason: 'script_failure', turn_ran_in_job: true
                )

                handle_event
              end
            end

            context 'when the only checkpoint is older than the job, so its turn never started' do
              before do
                create(:duo_workflows_checkpoint, workflow: workflow, project: project,
                  created_at: workload.created_at - 1.minute)
              end

              it 'logs that the turn did not run' do
                expect(Gitlab::AppLogger).to receive(:warn)
                  .with(hash_including(message: 'duo_workflow_job_failed_after_rest', turn_ran_in_job: false))

                handle_event
              end
            end

            context 'when the session has no checkpoint at all' do
              it 'logs that the turn did not run' do
                expect(Gitlab::AppLogger).to receive(:warn)
                  .with(hash_including(message: 'duo_workflow_job_failed_after_rest', turn_ran_in_job: false))

                handle_event
              end
            end

            context 'when the session reads its checkpoints from headers' do
              before do
                workflow.update!(incremental_checkpoints_enabled: true)
                create(:duo_workflows_checkpoint_header, workflow: workflow, created_at: workload.created_at + 1.minute)
              end

              it 'logs the failure as one after the turn' do
                expect(Gitlab::AppLogger).to receive(:warn)
                  .with(hash_including(message: 'duo_workflow_job_failed_after_rest', turn_ran_in_job: true))

                handle_event
              end
            end
          end

          context 'when a build has a failure reason' do
            let!(:build) { create(:ci_build, :failed, pipeline: pipeline, failure_reason: :script_failure) }

            it 'passes the failure reason as summary to UpdateWorkflowStatusService' do
              expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).to receive(:new)
                .with(hash_including(summary: "Error during Session: script_failure"))
                .and_call_original

              handle_event
            end
          end
        end

        context 'when the pipeline was cancelled' do
          let(:status) { 'failed' }

          before do
            pipeline.update_columns(status: 'canceled')
            create(:ci_build, :canceled, pipeline: pipeline)
            allow_duo_access
          end

          it 'stops the session with the stop event' do
            expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).to receive(:new)
              .with(workflow: workflow, status_event: 'stop', current_user: workflow.user, skip_authorization: true)
              .and_call_original

            expect { handle_event }.to change { workflow.reload.status_name }.to(:stopped)
          end

          context 'when the stop cannot lock the mailbox messages in time' do
            before do
              allow(Ai::DuoWorkflows::Event).to receive(:queued_mailbox_messages)
                .and_raise(ActiveRecord::LockWaitTimeout)
            end

            it 'raises, so that the stop is sent again', :aggregate_failures do
              expect { handle_event }.to raise_error(described_class::StopNotAppliedError)
              expect(workflow.reload.status_name).not_to eq(:stopped)
            end

            it 'raises an error that Sidekiq retries without reporting it' do
              expect { handle_event }.to raise_error(::Gitlab::SidekiqMiddleware::RetryError)
            end
          end
        end

        context 'when workload status is finished' do
          let(:status) { 'finished' }

          %i[created running].each do |workflow_status|
            context "when the session is still #{workflow_status}" do
              let(:workflow) do
                create(:duo_workflows_workflow, project: project, status: status_enum(workflow_status))
              end

              it 'drops the session instead of leaving it to the cleanup cron' do
                expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).to receive(:new).with(
                  workflow: workflow,
                  status_event: 'drop',
                  current_user: workflow.user,
                  summary: described_class::RECONCILE_SUMMARY,
                  drop_reason: 'no_status_reported',
                  skip_authorization: true
                ).and_call_original

                handle_event
              end

              it 'ends the session as failed' do
                expect { handle_event }.to change { workflow.reload.status_name }.to(:failed)
              end
            end
          end

          context 'when the session already reported a terminal status' do
            let(:workflow) { create(:duo_workflows_workflow, :finished, project: project) }

            it 'does not call UpdateWorkflowStatusService' do
              expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)

              handle_event
            end

            it 'does not notify the session page' do
              expect(GraphqlTriggers).not_to receive(:workflow_events_updated)

              handle_event
            end
          end

          # The session rested before the job wound down, so no status change tells the page.
          context 'when the session rests at idle' do
            let(:workflow) { create(:duo_workflows_workflow, :idle, project: project) }

            it 'keeps the session idle and tells the session page that the job ended', :aggregate_failures do
              expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)
              expect(GraphqlTriggers).to receive(:workflow_events_updated).with(workflow)

              expect { handle_event }.not_to change { workflow.reload.status_name }
            end

            it 'does not fail the job when the notification fails' do
              allow(GraphqlTriggers).to receive(:workflow_events_updated).and_raise(StandardError, 'down')
              expect(Gitlab::ErrorTracking).to receive(:track_exception)
                .with(instance_of(StandardError), workflow_id: workflow.id)

              expect { handle_event }.not_to raise_error
            end
          end

          # `drop` is a legal transition from all of these, so without the status guard the
          # reconcile would kill sessions that are legitimately waiting on a human.
          %i[paused input_required plan_approval_required tool_call_approval_required].each do |workflow_status|
            context "when the session is #{workflow_status}" do
              let(:workflow) do
                create(:duo_workflows_workflow, project: project, status: status_enum(workflow_status))
              end

              it 'does not call UpdateWorkflowStatusService' do
                expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)

                handle_event
              end
            end
          end
        end

        # A retried session has more than one workload, so an event can arrive for one the
        # session has already moved past. Acting on it would fail a session that is running.
        context 'when a newer workload exists for the workflow' do
          before do
            newer_workload = create(:ci_workload,
              project: project,
              pipeline: create(:ci_pipeline, project: project),
              created_at: 1.hour.from_now)
            create(:duo_workflows_workload, workflow: workflow, workload: newer_workload, project: project)

            workflow.update!(status: status_enum(:running))
          end

          %w[finished failed].each do |workload_status|
            context "when the event workload status is #{workload_status}" do
              let(:status) { workload_status }

              it 'leaves the session alone because the event is for a superseded workload' do
                expect(Ai::DuoWorkflows::UpdateWorkflowStatusService).not_to receive(:new)

                expect { handle_event }.not_to change { workflow.reload.status_name }
              end
            end
          end

          it 'logs the skip so superseded events are visible' do
            expect(Gitlab::AppLogger).to receive(:info).with(
              hash_including(
                message: 'duo_workflow_stale_workload_event_skipped',
                workflow_id: workflow.id,
                workload_id: workload.id
              )
            )

            handle_event
          end
        end

        context 'when the workflow fails with a failure reason' do
          let(:status) { 'failed' }
          let!(:build) { create(:ci_build, :failed, pipeline: pipeline, failure_reason: :script_failure) }

          context 'when the user has Duo access' do
            before do
              allow_duo_access
            end

            it 'enqueues GenerateWorkflowSummaryWorker' do
              expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).to receive(:perform_async).with(workflow.id)

              handle_event
            end
          end

          # Ending the session needs no access, but the summary sends the job log to the LLM as that user.
          context 'when the user has lost Duo access' do
            it 'ends the session but does not enqueue GenerateWorkflowSummaryWorker', :aggregate_failures do
              expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).not_to receive(:perform_async)

              expect { handle_event }.to change { workflow.reload.status_name }.to(:failed)
            end
          end
        end

        context 'when the workflow fails with no failure reason' do
          let(:status) { 'failed' }

          it 'does not enqueue GenerateWorkflowSummaryWorker' do
            expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).not_to receive(:perform_async)

            handle_event
          end
        end

        context 'when the workflow finishes successfully' do
          let(:status) { 'finished' }

          it 'does not enqueue GenerateWorkflowSummaryWorker' do
            expect(Ai::DuoWorkflows::GenerateWorkflowSummaryWorker).not_to receive(:perform_async)

            handle_event
          end
        end

        it 'emits workload completion metrics' do
          expect(Gitlab::AppLogger).to receive(:info).with(
            hash_including(
              message: 'duo_workflow_workload_completed',
              pipeline_id: pipeline.id,
              pipeline_status: 'success',
              workflow_id: workflow.id,
              workflow_definition: workflow.workflow_definition
            )
          )

          handle_event
        end
      end
    end
  end

  def allow_duo_access
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    allow_next_found_instance_of(User) do |user|
      allow(user).to receive(:allowed_to_use?).and_return(true)
    end
  end

  def status_enum(status)
    Ai::DuoWorkflows::Workflow.state_machine.states[status].value
  end
end
