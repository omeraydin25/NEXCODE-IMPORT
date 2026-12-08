# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::Concerns::WorkloadMetrics, feature_category: :duo_agent_platform do
  let(:test_class) do
    Class.new do
      include Ai::DuoWorkflows::Concerns::WorkloadMetrics

      public :track_workload_completion_metrics
    end
  end

  let(:instance) { test_class.new }

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, maintainer_of: project) }

  describe '#track_workload_completion_metrics' do
    let(:pipeline) { create(:ci_pipeline, project: project, user: user, source: :duo_workflow) }
    let(:runner) { create(:ci_runner) }
    let(:yaml_variables) { [{ key: 'GIT_STRATEGY', value: 'fetch' }] }
    let!(:build) do
      create(:ci_build, pipeline: pipeline, project: project, user: user, runner: runner,
        yaml_variables: yaml_variables).tap do |b|
        b.update_columns(
          queued_at: 2.minutes.ago,
          started_at: 1.minute.ago,
          finished_at: Time.current
        )
      end
    end

    let(:workload) { create(:ci_workload, pipeline: pipeline, project: project) }

    let(:workflow) do
      create(:duo_workflows_workflow,
        project: project,
        user: user,
        workflow_definition: workflow_definition,
        status: 1
      )
    end

    let(:workflow_definition) { 'fix_pipeline/v1' }

    context 'when workflow has a workload with a pipeline' do
      before do
        create(:duo_workflows_workload, workflow: workflow, workload: workload, project: project)
        pipeline.update_columns(duration: 180, status: 'success')
      end

      it 'emits the duo_workflow_workload_completed internal event', :freeze_time do
        expect(instance).to receive(:track_internal_event).with(
          'duo_workflow_workload_completed',
          user: workflow.user,
          project: workflow.project,
          additional_properties: hash_including(
            label: 'success',
            value: 180,
            workflow_id: workflow.id.to_s,
            workflow_definition: 'fix_pipeline/v1'
          )
        )

        instance.track_workload_completion_metrics(workflow, workload: workload)
      end

      it 'logs a structured message with pipeline and timing data' do
        expect(Gitlab::AppLogger).to receive(:info).with(
          hash_including(
            message: 'duo_workflow_workload_completed',
            workflow_id: workflow.id,
            workflow_definition: 'fix_pipeline/v1',
            project_id: project.id,
            pipeline_id: pipeline.id,
            pipeline_status: 'success',
            pipeline_duration: 180,
            runner_id: runner.id
          )
        )

        instance.track_workload_completion_metrics(workflow, workload: workload)
      end

      it 'reports a runner clone job as not using a reference repository' do
        expect(instance).to receive(:track_internal_event).with(
          'duo_workflow_workload_completed',
          user: workflow.user,
          project: workflow.project,
          additional_properties: hash_including(reference_repository: 'false')
        )
        expect(Gitlab::AppLogger).to receive(:info).with(hash_including(reference_repository: false))

        instance.track_workload_completion_metrics(workflow, workload: workload)
      end

      context 'when the job cloned using a reference repository' do
        let(:yaml_variables) do
          [
            { key: 'GIT_STRATEGY', value: 'empty' },
            { key: 'DUO_WORKFLOW_REFERENCE_REPOSITORY_PATH', value: '/opt/duo/ref.git' }
          ]
        end

        it 'reports it in both the event and log' do
          expect(instance).to receive(:track_internal_event).with(
            'duo_workflow_workload_completed',
            user: workflow.user,
            project: workflow.project,
            additional_properties: hash_including(reference_repository: 'true')
          )
          expect(Gitlab::AppLogger).to receive(:info).with(hash_including(reference_repository: true))

          instance.track_workload_completion_metrics(workflow, workload: workload)
        end
      end

      context 'when reading the job variables fails' do
        before do
          allow(::Gitlab::DuoWorkflow::GitStrategy).to receive(:reference_repository_workload?)
            .and_raise(StandardError, 'boom')
        end

        it 'still reports the completion without reference_repository', :aggregate_failures do
          expect(::Gitlab::ErrorTracking).to receive(:track_exception)
            .with(instance_of(StandardError), workflow_id: workflow.id)
          expect(instance).to receive(:track_internal_event).with(
            'duo_workflow_workload_completed',
            user: workflow.user,
            project: workflow.project,
            additional_properties: hash_excluding(:reference_repository)
          )
          expect(Gitlab::AppLogger).to receive(:info).with(hash_including(reference_repository: nil))

          instance.track_workload_completion_metrics(workflow, workload: workload)
        end
      end

      context 'with a different workflow definition' do
        let(:workflow_definition) { 'software_development' }

        it 'still emits the event with the workflow_definition in the log' do
          expect(Gitlab::AppLogger).to receive(:info).with(
            hash_including(
              message: 'duo_workflow_workload_completed',
              workflow_definition: 'software_development'
            )
          )

          instance.track_workload_completion_metrics(workflow, workload: workload)
        end
      end

      context 'when pipeline has failed' do
        before do
          pipeline.update_columns(status: 'failed')
          build.update_columns(status: 'failed', failure_reason: 3)
        end

        it 'includes failure_reason in both the event and log' do
          expect(instance).to receive(:track_internal_event).with(
            'duo_workflow_workload_completed',
            user: workflow.user,
            project: workflow.project,
            additional_properties: hash_including(
              label: 'failed',
              property: 'stuck_or_timeout_failure'
            )
          )

          expect(Gitlab::AppLogger).to receive(:info).with(
            hash_including(
              pipeline_status: 'failed',
              failure_reason: 'stuck_or_timeout_failure'
            )
          )

          instance.track_workload_completion_metrics(workflow, workload: workload)
        end
      end
    end

    context 'when workload is nil' do
      it 'does not emit any event or log' do
        expect(instance).not_to receive(:track_internal_event)
        expect(Gitlab::AppLogger).not_to receive(:info)

        instance.track_workload_completion_metrics(workflow, workload: nil)
      end
    end
  end
end
