# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::CleanStuckWorkflowsService, feature_category: :duo_agent_platform do
  subject(:execute) { described_class.new.execute }

  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }

  describe '#execute' do
    using RSpec::Parameterized::TableSyntax

    where(:updated_when, :current_status, :expected_status) do
      "recent" | :created                      | :created
      "recent" | :running                      | :running
      "recent" | :paused                       | :paused
      "recent" | :finished                     | :finished
      "recent" | :failed                       | :failed
      "recent" | :stopped                      | :stopped
      "recent" | :input_required               | :input_required
      "recent" | :plan_approval_required       | :plan_approval_required
      "recent" | :tool_call_approval_required  | :tool_call_approval_required
      "old"    | :created                      | :failed
      "old"    | :running                      | :failed
      "old"    | :paused                       | :paused
      "old"    | :finished                     | :finished
      "old"    | :failed                       | :failed
      "old"    | :stopped                      | :stopped
      "old"    | :input_required               | :input_required
      "old"    | :plan_approval_required       | :plan_approval_required
      "old"    | :tool_call_approval_required  | :tool_call_approval_required
    end

    with_them do
      action = params[:current_status] == params[:expected_status] ? "keeps" : "changes"
      test_case_name = "#{action} #{params[:updated_when]} workflow status: " \
        "#{params[:current_status]} \u2192 #{params[:expected_status]}"
      it test_case_name do
        updated_at = updated_when == "old" ? 2.days.ago : 1.minute.ago
        workflow = create(:duo_workflows_workflow, project: project, user: user,
          status: status_enum(current_status), updated_at: updated_at)
        expect(workflow.reload.status).to eq(status_enum(current_status))

        if current_status != expected_status
          expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
            hash_including(
              name: "duo_session_failed",
              author: an_instance_of(::Gitlab::Audit::UnauthenticatedAuthor).and(having_attributes(name: '(System)')),
              scope: workflow.project,
              target: workflow,
              message: "Duo session failed: stuck session cleaned up after timeout"
            )
          ).and_call_original

          expect { execute }.to trigger_internal_events("cleanup_stuck_agent_platform_session")
                                  .with(category: "Ai::DuoWorkflows::CleanStuckWorkflowsService",
                                    user: workflow.user,
                                    project: workflow.project,
                                    additional_properties: {
                                      label: workflow.workflow_definition,
                                      value: workflow.id,
                                      property: "no_activity"
                                    })
                                  .and trigger_internal_events("agent_platform_session_dropped")
                                  .with(category: "Ai::DuoWorkflows::CleanStuckWorkflowsService",
                                    user: workflow.user,
                                    project: workflow.project,
                                    additional_properties: {
                                      label: workflow.workflow_definition,
                                      value: workflow.id,
                                      property: workflow.environment,
                                      drop_reason: "no_activity"
                                    })

          expect(workflow.reload.drop_reason).to eq("no_activity")
        end

        expect(workflow.reload.status).to eq(status_enum(expected_status))
      end
    end

    context 'with stale CLI sessions' do
      where(:source, :status, :expected_status) do
        :duo_cli_interactive | :created | :created
        :duo_cli_acp         | :created | :created
        :duo_cli_interactive | :running | :failed
        :duo_cli_run         | :created | :failed
      end

      with_them do
        it 'only exempts interactive sessions that have not started' do
          workflow = create(:duo_workflows_workflow, :duo_cli, status, source_type: source, project: project,
            user: user, updated_at: 2.days.ago)

          execute

          expect(workflow.reload.status_name).to eq(expected_status)
        end
      end
    end

    it 'drops a stale CI session even when its environment was not supplied' do
      workflow = create(:duo_workflows_workflow, :running, environment: nil, project: project, user: user,
        updated_at: 2.days.ago)
      create(:duo_workflows_workload, workflow: workflow)

      execute

      expect(workflow.reload.status_name).to eq(:failed)
    end

    describe 'subscription trigger' do
      let_it_be_with_reload(:workflow) { create(:duo_workflows_workflow, :running, project: project, user: user) }

      before do
        workflow.update_column(:updated_at, 2.days.ago)
      end

      it 'publishes the latest checkpoint of a dropped workflow' do
        # Postgres keeps microseconds, and created_at is part of the checkpoint's primary key.
        checkpoint = create(:duo_workflows_checkpoint, workflow: workflow, project: workflow.project,
          created_at: Time.current.floor(6))
        workflow.update_column(:updated_at, 2.days.ago)

        expect(GraphqlTriggers).to receive(:workflow_events_updated).with(checkpoint)

        execute
      end

      it 'publishes the workflow when it has no checkpoint' do
        expect(GraphqlTriggers).to receive(:workflow_events_updated).with(workflow)

        execute
      end

      it 'does not publish when the workflow fails to drop' do
        allow_next_found_instance_of(Ai::DuoWorkflows::Workflow) do |instance|
          allow(instance).to receive(:save).and_return(false)
        end

        expect(GraphqlTriggers).not_to receive(:workflow_events_updated)

        execute
      end

      it 'keeps cleaning up when publishing fails' do
        error = StandardError.new('broadcast failed')
        allow(GraphqlTriggers).to receive(:workflow_events_updated).and_raise(error)

        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, workflow_id: workflow.id)
        expect(execute).to be_success
        expect(workflow.reload.status).to eq(status_enum(:failed))
      end
    end

    context 'when the workflow fails to drop' do
      it 'does not track events for a workflow that was not dropped' do
        workflow = create(:duo_workflows_workflow, :running, project: project, user: user, updated_at: 2.days.ago)

        allow_next_found_instance_of(Ai::DuoWorkflows::Workflow) do |instance|
          allow(instance).to receive(:save).and_return(false)
        end

        expect(::Gitlab::Audit::Auditor).not_to receive(:audit)

        expect { execute }.not_to trigger_internal_events(
          "cleanup_stuck_agent_platform_session", "agent_platform_session_dropped"
        )

        expect(workflow.reload.status).to eq(status_enum(:running))
      end

      it 'logs the skipped workflow so it is not silently left behind' do
        workflow = create(:duo_workflows_workflow, :running, project: project, user: user, updated_at: 2.days.ago)

        allow_next_found_instance_of(Ai::DuoWorkflows::Workflow) do |instance|
          allow(instance).to receive(:save).and_return(false)
        end

        expect(Gitlab::AppLogger).to receive(:warn).with(
          hash_including(
            message: 'duo_workflow_stuck_cleanup_failed',
            workflow_id: workflow.id,
            original_status: 'running'
          )
        )

        execute
      end
    end

    context 'when the workflow fails a validation unrelated to the transition' do
      # Production shape: the row was valid when written, then the messaging callback schema
      # started requiring `adapter`.
      let_it_be_with_reload(:workflow) do
        create(:duo_workflows_workflow, :running, project: project, user: user, updated_at: 2.days.ago)
      end

      before do
        workflow.update_column(:messaging_callback_context, { 'channel' => 'C123' })
      end

      it 'drops it anyway' do
        expect(workflow).not_to be_valid
        expect(Gitlab::AppLogger).not_to receive(:warn)
          .with(hash_including(message: 'duo_workflow_stuck_cleanup_failed'))

        execute

        expect(workflow.reload).to have_attributes(status_name: :failed, drop_reason: 'no_activity')
      end

      it 'records the drop', :prometheus do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(name: 'duo_session_failed'))
        expect(::Gitlab::EventStore).to receive(:publish)
          .with(an_instance_of(Ai::DuoWorkflows::WorkflowFailedEvent)).at_least(:once).and_call_original

        expect { execute }.to change {
          described_class::STUCK_WORKFLOWS_COUNTER.get(status: 'running', flow_type: 'software_development')
        }.by(1)
      end
    end

    context 'with a namespace-level workflow' do
      let_it_be_with_reload(:workflow) do
        create(:duo_workflows_workflow, :running, namespace: create(:group), user: user, updated_at: 2.days.ago)
      end

      it 'emits the internal event scoped to the namespace' do
        expect { execute }.to trigger_internal_events("cleanup_stuck_agent_platform_session")
                        .with(category: "Ai::DuoWorkflows::CleanStuckWorkflowsService",
                          user: workflow.user,
                          project: nil,
                          namespace: workflow.namespace,
                          additional_properties: {
                            label: workflow.workflow_definition,
                            value: workflow.id,
                            property: "no_activity"
                          })
      end

      it 'emits the dropped event scoped to the namespace' do
        expect { execute }.to trigger_internal_events("agent_platform_session_dropped")
                        .with(category: "Ai::DuoWorkflows::CleanStuckWorkflowsService",
                          user: workflow.user,
                          project: nil,
                          namespace: workflow.namespace,
                          additional_properties: {
                            label: workflow.workflow_definition,
                            value: workflow.id,
                            property: workflow.environment,
                            drop_reason: "no_activity"
                          })
      end

      it 'emits the audit event scoped to the namespace' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
          hash_including(name: "duo_session_failed", scope: workflow.namespace)
        ).and_call_original

        execute

        expect(workflow.reload.status).to eq(status_enum(:failed))
      end
    end
  end

  describe 'Prometheus counter', :prometheus do
    let(:counter) { described_class::STUCK_WORKFLOWS_COUNTER }

    it 'increments the stuck workflows counter with the original status and flow type labels' do
      create(:duo_workflows_workflow, project: project, user: user, status: status_enum(:created),
        updated_at: 2.days.ago)
      create(:duo_workflows_workflow, project: project, user: user, status: status_enum(:created),
        updated_at: 2.days.ago)
      create(:duo_workflows_workflow, project: project, user: user, status: status_enum(:running),
        updated_at: 2.days.ago)

      expect { execute }
        .to change { counter.get(status: 'created', flow_type: 'software_development') }.by(2)
        .and change { counter.get(status: 'running', flow_type: 'software_development') }.by(1)
    end

    it 'counts each flow type separately' do
      create(:duo_workflows_workflow, :agentic_chat, project: project, user: user, status: status_enum(:running),
        updated_at: 2.days.ago)
      create(:duo_workflows_workflow, project: project, user: user, status: status_enum(:running),
        updated_at: 2.days.ago)

      expect { execute }
        .to change { counter.get(status: 'running', flow_type: 'chat') }.by(1)
        .and change { counter.get(status: 'running', flow_type: 'software_development') }.by(1)
    end

    it 'does not increment the counter for recent workflows' do
      create(:duo_workflows_workflow, project: project, user: user, status: status_enum(:created),
        updated_at: 1.minute.ago)

      expect { execute }.not_to change { counter.get(status: 'created', flow_type: 'software_development') }
    end

    it 'does not increment the counter when the workflow fails to drop' do
      create(:duo_workflows_workflow, :running, project: project, user: user, updated_at: 2.days.ago)

      allow_next_found_instance_of(Ai::DuoWorkflows::Workflow) do |instance|
        allow(instance).to receive(:save).and_return(false)
      end

      expect { execute }.not_to change { counter.get(status: 'running', flow_type: 'software_development') }
    end
  end

  describe 'work item AI session broadcasts' do
    before do
      stub_licensed_features(ai_workflows: true)
    end

    it 'broadcasts once for a stuck session linked to a work item' do
      issue = create(:issue, project: project)
      create(:duo_workflows_workflow, project: project, user: user, issue: issue, status: status_enum(:running),
        updated_at: 2.days.ago)

      expect(WorkItems::BroadcastAiSessionChangeWorker).to receive(:perform_in)
        .with(WorkItems::BroadcastAiSessionChangeWorker::DELAY, issue.id).once

      execute
    end

    context 'when the work_items_realtime_ai_sessions feature flag is disabled' do
      before do
        stub_feature_flags(work_items_realtime_ai_sessions: false)
      end

      it 'does not add queries per session linked to a work item' do
        query_count_for(1, linked: true)

        extra_for_one = query_count_for(1, linked: true) - query_count_for(1, linked: false)
        extra_for_three = query_count_for(3, linked: true) - query_count_for(3, linked: false)

        expect(extra_for_three).to be <= extra_for_one
      end

      def query_count_for(stuck_count, linked:)
        stuck_count.times do
          session_project = create(:project, group: create(:group, parent: create(:group)))
          issue = create(:issue, project: session_project) if linked
          create(:duo_workflows_workflow, project: session_project, user: user, issue: issue,
            status: status_enum(:running), updated_at: 2.days.ago)
        end

        ActiveRecord::QueryRecorder.new { described_class.new.execute }.count
      end
    end
  end

  def status_enum(status)
    Ai::DuoWorkflows::Workflow.state_machine.states[status].value
  end
end
