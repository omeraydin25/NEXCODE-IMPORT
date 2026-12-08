# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::RunFlowScheduleWorker, feature_category: :dap_triggers do
  include_context 'with scheduled triggers available'

  let_it_be_with_reload(:project) { create(:project, :in_group) }
  let!(:flow_trigger) { create(:ai_flow_trigger, :autonomous, project: project) }
  let!(:schedule) do
    create(:ai_flow_schedule, flow_trigger: flow_trigger, project: project, description: 'Nightly run')
  end

  let(:options) { {} }
  let(:schedule_id) { schedule.id }

  subject(:perform) { described_class.new.perform(schedule_id, options) }

  shared_examples 'skips execution with a logged error' do |error_message, reason|
    it 'logs a skipped outcome and does not execute a flow' do
      expect(Gitlab::AppLogger).to receive(:info).with(
        a_hash_including(
          'message' => 'Scheduled flow run skipped',
          'outcome' => 'skipped',
          'outcome_reason' => reason.to_s,
          'trigger_source' => 'scheduled',
          'flow_schedule_id' => schedule_id,
          'error_message' => error_message
        )
      )
      expect(Gitlab::AppLogger).not_to receive(:error)
      expect(Ai::FlowTriggers::RunService).not_to receive(:new)

      perform
    end
  end

  shared_examples 'records the skip reason on the schedule' do |reason_message|
    it 'stores the reason without counting a failure or notifying owners' do
      expect(NotificationService).not_to receive(:new)

      expect { perform }.to not_change { schedule.reload.consecutive_failure_count }
        .and not_change { schedule.reload.active }

      expect(schedule.reload).to have_attributes(last_run_status: 'skipped', last_run_error: reason_message)
    end
  end

  shared_examples 'leaves the last run alone' do
    it 'does not overwrite the previous run' do
      schedule.update!(last_run_status: :success, last_run_at: 1.day.ago, last_run_error: nil)

      expect { perform }.not_to change {
        schedule.reload.attributes.values_at('last_run_status', 'last_run_error', 'last_run_at')
      }
    end
  end

  describe '#perform' do
    context 'when the schedule does not exist' do
      let(:schedule_id) { non_existing_record_id }

      it_behaves_like 'skips execution with a logged error', 'Schedule not found', :schedule_not_found

      it 'logs only what it can know without the schedule row' do
        expect(Gitlab::AppLogger).to receive(:info).with({
          'class_name' => described_class.name,
          'message' => 'Scheduled flow run skipped',
          'outcome' => 'skipped',
          'outcome_reason' => 'schedule_not_found',
          'trigger_source' => 'scheduled',
          'flow_schedule_id' => schedule_id,
          'error_message' => 'Schedule not found'
        })

        perform
      end
    end

    context 'when the schedule was deactivated after being enqueued' do
      before do
        schedule.update!(active: false)
      end

      it_behaves_like 'skips execution with a logged error',
        'Schedule is not active, skipping scheduled run', :schedule_inactive

      it 'does not record a failure or notify owners' do
        expect(NotificationService).not_to receive(:new)

        expect { perform }.not_to change { schedule.reload.consecutive_failure_count }
      end

      it_behaves_like 'leaves the last run alone'

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        # Reactivating recalculates next_run_at, so there is nothing to advance here.
        it 'does not advance next_run_at' do
          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.not_to change { schedule.reload.next_run_at }
          end
        end
      end
    end

    context 'when the schedule has no flow trigger' do
      before do
        allow_next_found_instance_of(Ai::FlowSchedule) do |instance|
          allow(instance).to receive(:flow_trigger).and_return(nil)
        end
      end

      it_behaves_like 'skips execution with a logged error',
        'Flow trigger not found for schedule', :flow_trigger_not_found

      it_behaves_like 'leaves the last run alone'
    end

    context 'when the schedule has no project' do
      before do
        allow_next_found_instance_of(Ai::FlowSchedule) do |instance|
          allow(instance).to receive(:project).and_return(nil)
        end
      end

      it_behaves_like 'skips execution with a logged error',
        'Project not found for schedule', :project_not_found

      it 'logs the schedule identifiers without the project ones' do
        expect(Gitlab::AppLogger).to receive(:info).with({
          'class_name' => described_class.name,
          'message' => 'Scheduled flow run skipped',
          'outcome' => 'skipped',
          'outcome_reason' => 'project_not_found',
          'trigger_source' => 'scheduled',
          'flow_schedule_id' => schedule.id,
          'flow_trigger_id' => flow_trigger.id,
          'error_message' => 'Project not found for schedule'
        })

        perform
      end
    end

    context 'when the ai_flow_schedules feature flag is disabled for the project' do
      before do
        stub_feature_flags(ai_flow_schedules: false)
      end

      it_behaves_like 'skips execution with a logged error',
        'Flow schedules are not enabled for this project, skipping scheduled run', :schedules_feature_flag_disabled

      it_behaves_like 'leaves the last run alone'
    end

    context 'when the ai_flow_schedules feature flag is enabled for a different project only' do
      let_it_be(:other_project) { create(:project) }

      before do
        stub_feature_flags(ai_flow_schedules: other_project)
      end

      it_behaves_like 'skips execution with a logged error',
        'Flow schedules are not enabled for this project, skipping scheduled run', :schedules_feature_flag_disabled

      it_behaves_like 'leaves the last run alone'
    end

    context 'when the project is archived' do
      before do
        project.update!(archived: true)
      end

      it_behaves_like 'skips execution with a logged error', 'Project or ancestors are archived', :project_archived

      it_behaves_like 'leaves the last run alone'
    end

    context 'when the project is scheduled for deletion' do
      before do
        allow_next_found_instance_of(Project) do |instance|
          allow(instance).to receive(:deletion_in_progress_or_scheduled_in_hierarchy_chain?).and_return(true)
        end
      end

      it_behaves_like 'skips execution with a logged error',
        'Project, namespace or ancestors are scheduled for deletion', :project_pending_deletion

      it_behaves_like 'leaves the last run alone'
    end

    context 'when scheduling and next_run_at is in the future' do
      let(:options) { { 'scheduling' => true } }

      before do
        schedule.update_column(:next_run_at, 1.hour.from_now)
      end

      it_behaves_like 'skips execution with a logged error', 'Schedule next run time is in future', :next_run_in_future

      it_behaves_like 'leaves the last run alone'
    end

    context 'when scheduling and next_run_at is not set' do
      let(:options) { { 'scheduling' => true } }
      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }

      before do
        schedule.update_column(:next_run_at, nil)
        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute).and_return(ServiceResponse.success)
      end

      it 'runs the flow and sets the next run time', :aggregate_failures do
        expect(run_service).to receive(:execute).with({ event: :scheduled })

        expect { perform }.to change { schedule.reload.next_run_at }.from(nil)
        expect(schedule.reload.last_run_status).to eq('success')
      end
    end

    context 'when the flow trigger is not active' do
      before do
        flow_trigger.update!(active: false)
      end

      it_behaves_like 'skips execution with a logged error',
        'Flow trigger is not active, skipping scheduled run', :trigger_inactive

      it 'does not record a failure or notify owners' do
        expect(NotificationService).not_to receive(:new)

        expect { perform }.not_to change { schedule.reload.consecutive_failure_count }
      end

      it_behaves_like 'leaves the last run alone'

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        it 'still advances next_run_at so the schedule resumes normally once reactivated' do
          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.to change { schedule.reload.next_run_at }
          end
        end
      end
    end

    context 'when the trigger no longer has the scheduled event type' do
      before do
        # Dropping the autonomous events gives the flow back to the consumer's
        # shared account, which is what UpdateService does on this edit.
        flow_trigger.update!(
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]], autonomous_service_account: nil
        )
      end

      it_behaves_like 'skips execution with a logged error',
        'Flow trigger no longer runs on a schedule, skipping scheduled run', :trigger_not_scheduled

      it_behaves_like 'leaves the last run alone'

      it 'does not record a failure, deactivate the schedule, or notify owners' do
        expect(NotificationService).not_to receive(:new)

        expect { perform }.to not_change { schedule.reload.consecutive_failure_count }
          .and not_change { schedule.reload.last_run_status }
          .and not_change { schedule.reload.active }
      end

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        it 'advances next_run_at and still skips the run', :aggregate_failures do
          expect(Ai::FlowTriggers::RunService).not_to receive(:new)

          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.to change { schedule.reload.next_run_at }
          end
        end
      end
    end

    context 'when experiment and beta features are turned off' do
      before do
        stub_application_setting(instance_level_ai_beta_features_enabled: false)
      end

      it_behaves_like 'skips execution with a logged error',
        'Scheduled automations require experiment and beta features, skipping scheduled run',
        :beta_features_unavailable

      it_behaves_like 'records the skip reason on the schedule',
        'Experiment and beta features are turned off for the instance or group.'

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        it 'still advances next_run_at so the schedule resumes once beta is turned back on' do
          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.to change { schedule.reload.next_run_at }
          end
        end
      end
    end

    context 'when scheduled automations are turned off for the project' do
      before do
        project.project_setting.update!(duo_scheduled_triggers_enabled: false)
      end

      it_behaves_like 'skips execution with a logged error',
        'Scheduled automations are turned off, skipping scheduled run', :scheduled_automations_disabled

      it_behaves_like 'records the skip reason on the schedule',
        'Scheduled automations are turned off for this project.'

      it 'logs every identifier an investigation needs' do
        expect(Gitlab::AppLogger).to receive(:info).with({
          'class_name' => described_class.name,
          'message' => 'Scheduled flow run skipped',
          'outcome' => 'skipped',
          'outcome_reason' => 'scheduled_automations_disabled',
          'trigger_source' => 'scheduled',
          'flow_schedule_id' => schedule.id,
          'flow_trigger_id' => flow_trigger.id,
          'gl_project_id' => project.id,
          'gl_root_namespace_id' => project.root_ancestor.id,
          'error_message' => 'Scheduled automations are turned off, skipping scheduled run'
        })

        perform
      end

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        it 'still advances next_run_at so the schedule resumes normally once re-enabled' do
          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.to change { schedule.reload.next_run_at }
          end
        end
      end
    end

    context 'when flow execution is turned off for the project' do
      before do
        project.project_setting.update!(duo_remote_flows_enabled: false)
      end

      it_behaves_like 'skips execution with a logged error',
        'Flow execution is turned off, skipping scheduled run', :flow_execution_disabled

      it_behaves_like 'records the skip reason on the schedule',
        'Flow execution is turned off for this project.'

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        it 'still advances next_run_at so the schedule resumes normally once re-enabled' do
          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.to change { schedule.reload.next_run_at }
          end
        end
      end
    end

    context 'when the flow does not support being scheduled' do
      # Ai::FlowTrigger refuses these combinations on create, so the only way to hold
      # one is a row that predates that validation.
      def make_scheduled_without_validation(trigger)
        trigger.update_column(:event_types, [::Ai::FlowTrigger::EVENT_TYPES[:scheduled]])
        trigger.reload
      end

      shared_examples 'fails the run without dispatching' do
        it 'records the failure without emailing the owner' do
          expect(Ai::FlowTriggers::RunService).not_to receive(:new)
          expect(NotificationService).not_to receive(:new)

          described_class.new.perform(stale_schedule.id, options)

          expect(stale_schedule.reload.last_run_error)
            .to eq(s_('AICatalog|Scheduled automations are not supported for this flow'))
          expect(stale_schedule.consecutive_failure_count).to eq(1)
        end

        it 'logs it as a failure, not a skip' do
          expect(Gitlab::AppLogger).to receive(:error).with(
            a_hash_including('outcome' => 'failed', 'outcome_reason' => 'unsupported_target')
          )
          expect(Gitlab::AppLogger).not_to receive(:info)

          described_class.new.perform(stale_schedule.id, options)
        end
      end

      context 'with an external agent' do
        let_it_be_with_reload(:external_agent_trigger) do
          make_scheduled_without_validation(
            create(:ai_flow_trigger, :for_catalog_consumer, project: project,
              ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :child_item_consumer,
                project: project, item: create(:ai_catalog_third_party_flow)))
          )
        end

        let_it_be_with_reload(:stale_schedule) do
          create(:ai_flow_schedule, flow_trigger: external_agent_trigger, project: project)
        end

        it_behaves_like 'fails the run without dispatching'
      end

      context 'with a configuration file flow' do
        let_it_be_with_reload(:config_path_trigger) do
          make_scheduled_without_validation(create(:ai_flow_trigger, project: project))
        end

        let_it_be_with_reload(:stale_schedule) do
          create(:ai_flow_schedule, flow_trigger: config_path_trigger, project: project)
        end

        it_behaves_like 'fails the run without dispatching'
      end

      context 'with a foundational flow that does not opt in' do
        let_it_be_with_reload(:foundational_trigger) do
          make_scheduled_without_validation(
            create(:ai_flow_trigger, :for_catalog_consumer, project: project,
              ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :child_item_consumer,
                project: project,
                item: create(:ai_catalog_flow, :public, foundational_flow_reference: 'recommend_reviewers/v1')))
          )
        end

        let_it_be_with_reload(:stale_schedule) do
          create(:ai_flow_schedule, flow_trigger: foundational_trigger, project: project)
        end

        it_behaves_like 'fails the run without dispatching'
      end
    end

    context 'when the trigger is scheduled but mixes in other event types' do
      before do
        flow_trigger.update_column(:event_types,
          [::Ai::FlowTrigger::EVENT_TYPES[:mention], ::Ai::FlowTrigger::EVENT_TYPES[:scheduled]])
        flow_trigger.reload
      end

      specify { expect([flow_trigger.scheduled?, flow_trigger.autonomous_only?]).to eq([true, false]) }

      it 'records the failure in the owners terms without emailing them', :aggregate_failures do
        expect(NotificationService).not_to receive(:new)

        perform

        expect(schedule.reload.last_run_error)
          .to eq(s_('AICatalog|Scheduled automations cannot be combined with other event types'))
        expect(schedule.consecutive_failure_count).to eq(1)
      end

      it 'starts no workflow' do
        expect { perform }.not_to change { Ai::DuoWorkflows::Workflow.count }
      end
    end

    context 'when the schedule is valid and due' do
      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }
      let(:response) { ServiceResponse.success }

      before do
        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute).and_return(response)
      end

      it 'runs the flow with scheduled trigger metadata and records success when scheduled triggers are enabled',
        :aggregate_failures do
        expect(project.duo_scheduled_triggers_enabled).to be(true)
        expect(Ai::FlowTriggers::RunService).to receive(:new).with(
          project: project,
          flow_trigger: flow_trigger,
          trigger_source: :scheduled,
          flow_schedule: schedule
        ).and_return(run_service)
        expect(run_service).to receive(:execute).with({ event: :scheduled })

        expect { perform }.to change { schedule.reload.last_run_status }.to('success')
      end

      # A project-scoped rollout is the normal way this feature is enabled, so the
      # flag must be read against the project and not the instance.
      context 'when the ai_flow_schedules feature flag is enabled for the project only' do
        before do
          stub_feature_flags(ai_flow_schedules: project)
        end

        it 'runs the flow' do
          expect(run_service).to receive(:execute)

          perform
        end
      end

      context 'when scheduling' do
        let(:options) { { 'scheduling' => true } }

        it 'advances next_run_at before executing' do
          travel_to(schedule.next_run_at + 1.minute) do
            expect { perform }.to change { schedule.reload.next_run_at }
          end
        end
      end

      context 'when not scheduling (for example a manual retry)' do
        it 'does not advance next_run_at' do
          expect { perform }.not_to change { schedule.reload.next_run_at }
        end
      end

      context 'when the response is wrapped in an array (response, workflow)' do
        let(:workflow) { instance_double(Ai::DuoWorkflows::Workflow) }
        let(:response) { [ServiceResponse.success, workflow] }

        it 'unwraps the response and records success' do
          perform

          expect(schedule.reload.last_run_status).to eq('success')
        end
      end

      context 'when execution succeeds' do
        it 'records success' do
          schedule.update!(consecutive_failure_count: 1, last_run_status: :execution_error)

          perform

          expect(schedule.reload).to have_attributes(
            consecutive_failure_count: 0,
            last_run_status: 'success',
            last_run_error: nil
          )
        end

        context 'when the response carries the workflow it created' do
          let(:workflow) { build_stubbed(:duo_workflows_workflow, project: project) }
          let(:response) { ServiceResponse.success(payload: { workflow: workflow }) }

          it 'logs a succeeded outcome at info with every identifier' do
            expect(Gitlab::AppLogger).to receive(:info).with({
              'class_name' => described_class.name,
              'message' => 'Scheduled flow run dispatched',
              'outcome' => 'succeeded',
              'trigger_source' => 'scheduled',
              'flow_schedule_id' => schedule.id,
              'flow_trigger_id' => flow_trigger.id,
              'gl_project_id' => project.id,
              'gl_root_namespace_id' => project.root_ancestor.id,
              'duo_workflow_id' => workflow.id
            })

            perform
          end
        end
      end

      context 'when execution returns an error response' do
        let(:response) { ServiceResponse.error(message: 'flow definition invalid') }

        it 'records the failure with the response message' do
          perform

          expect(schedule.reload).to have_attributes(
            last_run_status: 'execution_error',
            last_run_error: 'flow definition invalid',
            consecutive_failure_count: 1
          )
        end

        it 'logs a failed outcome with every identifier and the failure count' do
          expect(Gitlab::AppLogger).to receive(:error).with({
            'class_name' => described_class.name,
            'message' => 'Scheduled flow run failed',
            'outcome' => 'failed',
            'outcome_reason' => 'run_service_error',
            'trigger_source' => 'scheduled',
            'flow_schedule_id' => schedule.id,
            'flow_trigger_id' => flow_trigger.id,
            'gl_project_id' => project.id,
            'gl_root_namespace_id' => project.root_ancestor.id,
            'error_message' => 'flow definition invalid',
            'consecutive_failure_count' => 1,
            'deactivated' => false
          })

          perform
        end

        context 'when the failure message is longer than the field limit' do
          let(:response) { ServiceResponse.error(message: 'x' * 2000) }

          it 'truncates the logged message' do
            expect(Gitlab::AppLogger).to receive(:error).with(
              a_hash_including('error_message' => "#{'x' * 1021}...")
            )

            perform
          end
        end

        context 'when the response carries the workflow it failed to start' do
          let(:workflow) { build_stubbed(:duo_workflows_workflow, project: project) }
          let(:response) do
            ServiceResponse.error(
              message: 'repository is empty', payload: { workflow: workflow }, reason: :repository_empty
            )
          end

          it 'logs the workflow id so the stranded session can be traced' do
            expect(Gitlab::AppLogger).to receive(:error).with(
              a_hash_including(
                'outcome' => 'failed', 'outcome_reason' => 'repository_empty', 'duo_workflow_id' => workflow.id
              )
            )

            perform
          end
        end

        context 'when the response carries a reason' do
          let(:response) do
            ServiceResponse.error(message: 'flow definition invalid', reason: :invalid_flow_definition)
          end

          it 'logs the response reason rather than the generic fallback' do
            expect(Gitlab::AppLogger).to receive(:error).with(
              a_hash_including('outcome' => 'failed', 'outcome_reason' => 'invalid_flow_definition')
            )

            perform
          end
        end

        it 'records the failure without emailing anyone on a non-terminal failure', :aggregate_failures do
          expect(NotificationService).not_to receive(:new)

          expect { perform }
            .to change { schedule.reload.consecutive_failure_count }.from(0).to(1)
        end

        it 'sends one email only when consecutive failures deactivate the schedule', :aggregate_failures do
          project.add_maintainer(create(:user))

          non_terminal_failures = Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES - 1

          # `perform` is memoized, so call the worker directly for the earlier runs
          expect { non_terminal_failures.times { described_class.new.perform(schedule.id, options) } }
            .not_to have_enqueued_mail

          expect { perform }.to have_enqueued_mail(Notify, :ai_flow_schedule_deactivated_email).once
          expect(schedule.reload.active).to be(false)
        end

        it 'does not email or deactivate a schedule that alternates failures and successes', :aggregate_failures do
          project.add_maintainer(create(:user))

          responses = [response, ServiceResponse.success].cycle
          allow(run_service).to receive(:execute) { responses.next }

          runs = Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES * 2
          failure_counts = []

          # `perform` is memoized, so call the worker directly for each run
          alternating_runs = proc do
            runs.times do
              described_class.new.perform(schedule.id, options)
              failure_counts << schedule.reload.consecutive_failure_count
            end
          end

          expect(&alternating_runs).not_to have_enqueued_mail
          expect(failure_counts).to eq([1, 0] * Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES)
          expect(schedule.reload).to have_attributes(active: true, last_run_status: 'success')
        end

        context 'when the response has no message' do
          let(:response) { ServiceResponse.error(message: nil) }

          it 'falls back to a generic error message' do
            perform

            expect(schedule.reload.last_run_error).to eq('Unknown execution error')
          end
        end

        context 'when there is no response at all' do
          let(:response) { nil }

          it 'falls back to a generic error message' do
            perform

            expect(schedule.reload).to have_attributes(
              last_run_status: 'execution_error',
              last_run_error: 'Unknown execution error',
              consecutive_failure_count: 1
            )
          end
        end

        context 'when this failure crosses the consecutive-failure threshold' do
          before do
            schedule.update!(consecutive_failure_count: Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES - 1)
          end

          it 'deactivates the schedule and notifies owners and maintainers' do
            expect_next_instance_of(NotificationService) do |service|
              expect(service).to receive(:ai_flow_schedule_deactivated).with(instance_of(Ai::FlowSchedule))
            end

            perform

            expect(schedule.reload.active).to be(false)
          end

          it 'marks the outcome as deactivated instead of changing the message' do
            expect(Gitlab::AppLogger).to receive(:error).with(
              a_hash_including(
                'message' => 'Scheduled flow run failed',
                'outcome' => 'failed',
                'consecutive_failure_count' => Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES,
                'deactivated' => true
              )
            )

            perform
          end
        end
      end

      context 'when the response carries a reason the schedule cannot act on' do
        shared_examples 'skips the run without counting a failure' do |logged_message, reason|
          it 'logs the skip and leaves the failure count untouched' do
            expect(Gitlab::AppLogger).to receive(:info).with(
              a_hash_including(
                'message' => 'Scheduled flow run skipped',
                'outcome' => 'skipped',
                'outcome_reason' => reason.to_s,
                'flow_schedule_id' => schedule.id,
                'error_message' => "#{logged_message}, skipping scheduled run"
              )
            )
            expect(NotificationService).not_to receive(:new)

            expect { perform }.not_to change { schedule.reload.consecutive_failure_count }
          end

          it 'does not deactivate a schedule that is one failure from the threshold' do
            schedule.update!(consecutive_failure_count: Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES - 1)

            perform

            expect(schedule.reload).to have_attributes(active: true)
          end
        end

        context 'when the flow is blocked by a feature flag' do
          let(:response) do
            ServiceResponse.error(
              message: 'flow is disabled by a feature flag',
              reason: :flow_disabled_by_feature_flag
            )
          end

          it_behaves_like 'skips the run without counting a failure',
            'flow is disabled by a feature flag', :flow_disabled_by_feature_flag

          it_behaves_like 'leaves the last run alone'
        end

        context 'when autonomous service account execution is disabled' do
          let(:response) do
            ServiceResponse.error(
              message: 'cannot be triggered by non-human users',
              reason: :non_human_trigger_not_permitted
            )
          end

          it_behaves_like 'skips the run without counting a failure',
            'cannot be triggered by non-human users', :non_human_trigger_not_permitted

          it_behaves_like 'leaves the last run alone'
        end

        context 'when the namespace has exhausted its AI credits' do
          let(:response) do
            ServiceResponse.error(message: ['Usage quota exceeded'], reason: :usage_quota_exceeded)
          end

          let(:quota_service) { instance_double(Ai::FlowSchedules::QuotaExhaustedNotificationService) }

          before do
            allow(Ai::FlowSchedules::QuotaExhaustedNotificationService).to receive(:new)
              .with(project: project).and_return(quota_service)
            allow(quota_service).to receive_messages(notify: nil, outage_ended: nil)
          end

          it 'asks the quota service to email the owners' do
            perform

            expect(quota_service).to have_received(:notify).once
          end

          it 'does not let a notification failure deactivate the schedule' do
            allow(quota_service).to receive(:notify).and_raise(Redis::CannotConnectError)
            schedule.update!(consecutive_failure_count: Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES - 1)

            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(instance_of(Redis::CannotConnectError), schedule_id: schedule.id, flow_trigger_id: flow_trigger.id)

            expect { perform }.not_to change { schedule.reload.consecutive_failure_count }
            expect(schedule.reload).to have_attributes(active: true, last_run_status: 'skipped')
          end

          context 'when a later run succeeds' do
            before do
              perform
              allow(run_service).to receive(:execute).and_return(ServiceResponse.success)
            end

            it 'ends the outage' do
              described_class.new.perform(schedule.id)

              expect(quota_service).to have_received(:outage_ended).once
            end

            it 'does not end the outage again when the previous run was not skipped' do
              described_class.new.perform(schedule.id)
              described_class.new.perform(schedule.id)

              expect(quota_service).to have_received(:outage_ended).once
            end

            it 'reports a failure to end the outage and still records the success' do
              allow(quota_service).to receive(:outage_ended).and_raise(Redis::CannotConnectError)

              expect(Gitlab::ErrorTracking).to receive(:track_exception)
                .with(instance_of(Redis::CannotConnectError),
                  schedule_id: schedule.id, flow_trigger_id: flow_trigger.id)

              expect { described_class.new.perform(schedule.id) }.not_to raise_error
              expect(schedule.reload).to have_attributes(last_run_status: 'success', consecutive_failure_count: 0)
            end
          end

          it_behaves_like 'skips the run without counting a failure',
            'Usage quota exceeded', :usage_quota_exceeded

          it_behaves_like 'records the skip reason on the schedule',
            'No GitLab Credits remain for this billing period.'

          context 'when recording the skip fails' do
            before do
              allow_next_found_instance_of(Ai::FlowSchedule) do |instance|
                allow(instance).to receive(:record_skip!).and_raise(ActiveRecord::RecordInvalid)
              end
            end

            it 'reports the write and still logs the skip', :aggregate_failures do
              expect(Gitlab::ErrorTracking).to receive(:track_exception)
                .with(instance_of(ActiveRecord::RecordInvalid),
                  schedule_id: schedule.id, flow_trigger_id: flow_trigger.id)
              expect(Gitlab::AppLogger).to receive(:info).with(
                a_hash_including('message' => 'Scheduled flow run skipped', 'outcome' => 'skipped')
              )

              expect { perform }.not_to raise_error
            end
          end
        end
      end

      context 'when execution raises an error' do
        let(:error) { StandardError.new('boom') }

        before do
          allow(run_service).to receive(:execute).and_raise(error)
        end

        it 'records a generic failure message' do
          perform

          expect(schedule.reload.last_run_error).to eq(described_class::UNEXPECTED_ERROR_MESSAGE)
        end

        it 'tracks the exception' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            error, schedule_id: schedule.id, flow_trigger_id: flow_trigger.id
          )

          perform
        end

        it 'logs the failure under a distinct reason' do
          expect(Gitlab::AppLogger).to receive(:error).with(
            a_hash_including(
              'outcome' => 'failed',
              'outcome_reason' => 'unexpected_error',
              'error_message' => described_class::UNEXPECTED_ERROR_MESSAGE
            )
          )

          perform
        end

        it 'tracks a single failed dispatch under the same reason' do
          expect { perform }.to trigger_internal_events('dispatch_ai_flow_schedule_run').with(
            project: project,
            additional_properties: { label: 'failed', property: 'unexpected_error' }
          )
        end
      end
    end

    describe 'internal event tracking' do
      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }
      let(:response) { ServiceResponse.success }

      before do
        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute).and_return(response)
      end

      it 'tracks a succeeded dispatch against the project' do
        expect { perform }.to trigger_internal_events('dispatch_ai_flow_schedule_run').with(
          project: project,
          additional_properties: { label: 'succeeded' }
        )
      end

      it 'increments the success total and the distinct-project counter', :clean_gitlab_redis_shared_state do
        expect { perform }.to increment_usage_metrics(
          'counts.count_total_dispatch_ai_flow_schedule_run_succeeded_monthly',
          'redis_hll_counters.count_distinct_project_id_from_dispatch_ai_flow_schedule_run_monthly'
        )
      end

      context 'when execution fails' do
        let(:response) { ServiceResponse.error(message: 'flow definition invalid') }

        it 'tracks the outcome and the reason' do
          expect { perform }.to trigger_internal_events('dispatch_ai_flow_schedule_run').with(
            project: project,
            additional_properties: { label: 'failed', property: 'run_service_error' }
          )
        end

        it 'does not increment usage metrics', :clean_gitlab_redis_shared_state do
          expect { perform }.to not_increment_usage_metrics(
            'counts.count_total_dispatch_ai_flow_schedule_run_succeeded_monthly'
          )
        end
      end

      context 'when the run is skipped' do
        let(:response) { ServiceResponse.error(message: ['Usage quota exceeded'], reason: :usage_quota_exceeded) }

        it 'tracks the outcome and the reason' do
          expect { perform }.to trigger_internal_events('dispatch_ai_flow_schedule_run').with(
            project: project,
            additional_properties: { label: 'skipped', property: 'usage_quota_exceeded' }
          )
        end
      end

      context 'when the schedule does not exist' do
        let(:schedule_id) { non_existing_record_id }

        it 'still tracks the attempt, without a project' do
          expect { perform }.to trigger_internal_events('dispatch_ai_flow_schedule_run').with(
            additional_properties: { label: 'skipped', property: 'schedule_not_found' }
          )
        end
      end
    end

    describe 'reconciling the dedicated service account role before the run' do
      let!(:autonomous_trigger) { create(:ai_flow_trigger, :autonomous) }
      let(:autonomous_project) { autonomous_trigger.project }
      let(:dedicated_account) { autonomous_trigger.autonomous_service_account }
      let(:flow_account) { autonomous_trigger.ai_catalog_item_consumer.active_service_account }

      let!(:autonomous_schedule) do
        create(:ai_flow_schedule, flow_trigger: autonomous_trigger, project: autonomous_project)
      end

      let(:schedule_id) { autonomous_schedule.id }
      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }

      def dedicated_level
        autonomous_project.project_members.reset
        autonomous_project.member(dedicated_account)&.access_level
      end

      before do
        autonomous_project.add_developer(flow_account)
        autonomous_project.add_developer(dedicated_account)

        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute).and_return(ServiceResponse.success)
      end

      it 'follows the flow account down before running' do
        autonomous_project.member(flow_account).update!(access_level: Gitlab::Access::REPORTER)

        expect { perform }.to change { dedicated_level }
          .from(Gitlab::Access::DEVELOPER).to(Gitlab::Access::REPORTER)
      end

      it 'runs the flow once the role is in step' do
        expect(run_service).to receive(:execute)

        perform
      end

      context 'when the role cannot be reconciled' do
        before do
          allow_next_instance_of(::Ai::FlowTriggers::SyncAutonomousServiceAccountRoleService) do |service|
            allow(service).to receive(:execute).and_return(
              ServiceResponse.error(message: 'membership refused', reason: :validation_error, payload: payload)
            )
          end
        end

        context 'and the account would keep more access than the flow' do
          let(:payload) do
            { changed: false,
              access_level: Gitlab::Access::REPORTER,
              current_access_level: Gitlab::Access::MAINTAINER,
              effective_access_level: Gitlab::Access::MAINTAINER,
              excess_access: true }
          end

          it 'refuses the run instead of acting over-privileged' do
            expect(run_service).not_to receive(:execute)

            perform

            expect(autonomous_schedule.reload.last_run_error).to eq(described_class::EXCESS_ACCESS_MESSAGE)
          end

          it 'logs the refusal under a distinct reason' do
            expect(Gitlab::AppLogger).to receive(:error).with(
              a_hash_including(
                'outcome' => 'failed',
                'outcome_reason' => 'excess_service_account_access',
                'error_message' => described_class::EXCESS_ACCESS_MESSAGE
              )
            )

            perform
          end
        end

        context 'and the account would simply be short of access' do
          let(:payload) do
            { changed: false,
              access_level: Gitlab::Access::MAINTAINER,
              current_access_level: Gitlab::Access::DEVELOPER,
              effective_access_level: Gitlab::Access::DEVELOPER,
              excess_access: false }
          end

          it 'still runs' do
            expect(run_service).to receive(:execute)

            perform
          end
        end
      end

      context 'when the account inherits a higher role from an ancestor group' do
        before do
          autonomous_project.group.add_member(dedicated_account, Gitlab::Access::MAINTAINER)
        end

        it 'refuses the run even though the project row matches the flow' do
          expect(dedicated_level).to eq(Gitlab::Access::DEVELOPER)
          expect(run_service).not_to receive(:execute)

          perform

          expect(autonomous_schedule.reload.last_run_error).to eq(described_class::EXCESS_ACCESS_MESSAGE)
        end

        it 'refuses the run when the account holds no project row at all' do
          autonomous_project.member(dedicated_account).destroy!

          expect(run_service).not_to receive(:execute)

          perform

          expect(autonomous_schedule.reload.last_run_error).to eq(described_class::EXCESS_ACCESS_MESSAGE)
        end

        it 'still runs when the inherited role does not exceed the flow' do
          autonomous_project.member(flow_account).update!(access_level: Gitlab::Access::MAINTAINER)

          expect(run_service).to receive(:execute)

          perform
        end
      end

      context 'when a shared group grants the account higher access' do
        let_it_be(:shared_group) { create(:group) }

        before do
          shared_group.add_member(dedicated_account, Gitlab::Access::MAINTAINER)
          create(:project_group_link, project: autonomous_project, group: shared_group,
            group_access: Gitlab::Access::MAINTAINER)
        end

        it 'refuses the run' do
          expect(run_service).not_to receive(:execute)

          perform

          expect(autonomous_schedule.reload.last_run_error).to eq(described_class::EXCESS_ACCESS_MESSAGE)
        end
      end

      it 'runs after a successful demotion' do
        autonomous_project.member(flow_account).update!(access_level: Gitlab::Access::REPORTER)

        expect(run_service).to receive(:execute)

        perform

        expect(dedicated_level).to eq(Gitlab::Access::REPORTER)
      end

      context 'when keeping up with the flow would mean granting access' do
        it 'does not promote the account, and still runs' do
          autonomous_project.member(flow_account).update!(access_level: Gitlab::Access::MAINTAINER)

          expect(run_service).to receive(:execute)

          expect { perform }.not_to change { dedicated_level }
        end

        it 'does not re-add a lost membership, and the eligibility check refuses the run' do
          autonomous_project.member(dedicated_account).destroy!

          expect(run_service).to receive(:execute).and_return(
            ServiceResponse.error(message: 'Service account must be a member of the target project')
          )

          perform

          expect(dedicated_level).to be_nil
          expect(autonomous_schedule.reload.last_run_error)
            .not_to eq(described_class::EXCESS_ACCESS_MESSAGE)
        end
      end

      context 'when the flow account has left the project entirely' do
        before do
          autonomous_project.member(flow_account).destroy!
        end

        it 'refuses the run rather than acting on access the flow no longer has' do
          expect(run_service).not_to receive(:execute)

          perform

          expect(autonomous_schedule.reload.last_run_error).to eq(described_class::EXCESS_ACCESS_MESSAGE)
        end

        it 'leaves the membership alone rather than guessing at a role' do
          expect { perform }.not_to change { dedicated_level }
        end

        context 'and the dedicated account is not a member either' do
          before do
            autonomous_project.member(dedicated_account).destroy!
          end

          # Nothing to be over-privileged with, so this is left to the
          # eligibility check, which refuses a non-member with its own message.
          it 'does not refuse on excess access' do
            perform

            expect(autonomous_schedule.reload.last_run_error).not_to eq(described_class::EXCESS_ACCESS_MESSAGE)
          end
        end
      end

      context 'when the feature flag is disabled for the project' do
        before do
          stub_feature_flags(autonomous_service_account_execution: false)
        end

        it 'leaves the membership alone' do
          autonomous_project.member(flow_account).update!(access_level: Gitlab::Access::REPORTER)

          expect { perform }.not_to change { dedicated_level }
        end
      end
    end

    describe 'idempotency' do
      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }

      before do
        schedule.update!(next_run_at: 1.minute.ago)

        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute).and_return(ServiceResponse.success)
      end

      context 'with a scheduled run' do
        it_behaves_like 'an idempotent worker' do
          let(:job_args) { [schedule.id, { 'scheduling' => true }] }

          it 'executes the flow once because next_run_at is advanced before execution' do
            expect(run_service).to receive(:execute).once

            perform_idempotent_work
          end
        end
      end

      context 'with a manual run' do
        it_behaves_like 'an idempotent worker' do
          let(:job_args) { [schedule.id, {}] }

          # Without the 'scheduling' flag there is no next_run_at guard, so
          # re-execution is prevented by deduplicate :until_executed, not here.
          it 'executes the flow once per invocation' do
            expect(run_service).to receive(:execute).exactly(worker_exec_times).times

            perform_idempotent_work
          end
        end
      end
    end
  end
end
