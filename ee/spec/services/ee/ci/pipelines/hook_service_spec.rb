# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::Pipelines::HookService, feature_category: :continuous_integration do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:pipeline) { create(:ci_pipeline, :created, project: project, user: user) }

  subject(:service) { described_class.new(pipeline) }

  describe '#execute' do
    def expect_flow_trigger_service_with_hook_data
      trigger_service = instance_double(Ai::FlowTriggers::EventTriggerService)

      expect(Ai::FlowTriggers::EventTriggerService).to receive(:new).with(
        project: project,
        current_user: user,
        event: described_class::HOOK_NAME,
        data: satisfy { |data| data.to_h == hook_data }
      ).and_return(trigger_service)
      expect(trigger_service).to receive(:execute)
    end

    let(:hook_data) { { object_kind: 'pipeline' } }
    let(:pipeline_source) { 'push' }

    before do
      allow(Gitlab::DataBuilder::Pipeline).to receive(:build).with(pipeline).and_return(hook_data)
      allow(pipeline).to receive(:source).and_return(pipeline_source)
    end

    it 'executes flow triggers' do
      expect_flow_trigger_service_with_hook_data

      service.execute
    end

    context 'when the project has no hooks, integrations, or flow triggers' do
      context 'when the user can trigger flows' do
        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :trigger_ai_flow, project).and_return(true)
        end

        it 'does not build the hook data' do
          expect(Ai::FlowTrigger).to receive(:applicable_to_project).and_call_original
          expect(Gitlab::DataBuilder::Pipeline).not_to receive(:build)

          service.execute
        end
      end

      context 'when the user cannot trigger flows' do
        it 'does not build the hook data' do
          expect(Gitlab::DataBuilder::Pipeline).not_to receive(:build)

          service.execute
        end
      end
    end

    context 'with real flow triggers and a project hook' do
      let(:pipeline_source) { 'push' }

      let_it_be(:hook) { create(:project_hook, project: project, pipeline_events: true) }

      let_it_be(:matching_trigger) { create_pipeline_flow_trigger(source: 'push') }
      let_it_be(:filtered_out_trigger) { create_pipeline_flow_trigger(source: 'schedule') }

      def create_pipeline_flow_trigger(source:)
        create(:ai_flow_trigger, project: project,
          event_types: [Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {
            described_class::HOOK_NAME.to_s => {
              'rules' => [{ 'field' => 'object_attributes.source', 'operator' => 'eq', 'value' => source }]
            }
          })
      end

      before do
        allow(Gitlab::DataBuilder::Pipeline).to receive(:build).and_call_original
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :trigger_ai_flow, project).and_return(true)
      end

      it 'builds the payload once and runs only the matching trigger with it', :aggregate_failures do
        run_service = instance_double(Ai::FlowTriggers::RunService)

        expect(Gitlab::DataBuilder::Pipeline).to receive(:build).with(pipeline).once.and_call_original
        expect(Ai::FlowTriggers::RunService).to receive(:new)
          .with(project: project, current_user: user, flow_trigger: matching_trigger, resource: pipeline,
            parent_workflow: nil)
          .and_return(run_service)
        expect(run_service).to receive(:execute) do |params|
          expect(params[:event]).to eq(described_class::HOOK_NAME)
          expect(Gitlab::Json::SafeParser.parse(params[:input])).to include(
            'object_kind' => 'pipeline',
            'object_attributes' => include('id' => pipeline.id, 'source' => 'push')
          )
        end

        service.execute
      end
    end

    ::Enums::Ci::Pipeline.gitlab_controlled_sources.each_key do |source|
      context "when pipeline is triggered by #{source}" do
        let(:pipeline_source) { source.to_s }

        it 'does not trigger AI Flows' do
          expect(Ai::FlowTriggers::EventTriggerService).not_to receive(:new)

          service.execute
        end
      end
    end

    context 'when pipeline comes from an external CI system' do
      let(:pipeline_source) { 'external' }

      it 'does not trigger AI Flows' do
        expect(Ai::FlowTriggers::EventTriggerService).not_to receive(:new)

        service.execute
      end

      context 'without stubbing the pipeline source' do
        let(:external_pipeline) { create(:ci_pipeline, project: project, user: user, source: :external) }

        it 'does not trigger AI Flows' do
          expect(Ai::FlowTriggers::EventTriggerService).not_to receive(:new)

          described_class.new(external_pipeline).execute
        end
      end
    end

    context 'when one flow trigger raises' do
      let_it_be(:raising_trigger) { create_empty_filter_pipeline_trigger }
      let_it_be(:later_trigger) { create_empty_filter_pipeline_trigger }

      def create_empty_filter_pipeline_trigger
        create(:ai_flow_trigger, project: project,
          event_types: [Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
          filter: {})
      end

      before do
        allow(Gitlab::DataBuilder::Pipeline).to receive(:build).and_call_original
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :trigger_ai_flow, project).and_return(true)
      end

      it 'does not raise from PipelineHooksWorker', :aggregate_failures do
        executed_ids = []

        allow(Ai::FlowTriggers::RunService).to receive(:new) do |flow_trigger:, **_|
          run_service = instance_double(Ai::FlowTriggers::RunService)
          allow(run_service).to receive(:execute) do
            executed_ids << flow_trigger.id
            raise StandardError, 'boom' if executed_ids.size == 1
          end
          run_service
        end

        expect(Gitlab::ErrorTracking).to receive(:track_exception).once do |error, extra|
          expect(error).to be_a(StandardError)
          expect(error.message).to eq('boom')
          expect(extra).to include(
            flow_trigger_id: executed_ids.first,
            project_id: project.id,
            resource_id: pipeline.id
          )
        end

        expect { PipelineHooksWorker.new.perform(pipeline.id) }.not_to raise_error
        expect(executed_ids).to contain_exactly(raising_trigger.id, later_trigger.id)
      end
    end

    context 'when project has active hooks' do
      let!(:hook) { create(:project_hook, project: project, pipeline_events: true) }

      it 'calls both parent execute and the flow trigger service' do
        expect(pipeline.project).to receive(:execute_hooks).with(hook_data, described_class::HOOK_NAME)
        expect_flow_trigger_service_with_hook_data

        service.execute
      end
    end

    describe 'the fix loop job for a failed pipeline', feature_category: :dap_triggers do
      let(:fix_loop_worker) { Ai::FlowTriggers::FixLoop::PipelineFailedWorker }

      it 'is queued before the flow triggers run, so a flow trigger that raises does not skip it' do
        expect(fix_loop_worker).to receive(:queue_for).with(pipeline).ordered
        expect(Ai::FlowTriggers::EventTriggerService).to receive(:new).ordered.and_raise(StandardError, 'trigger')

        expect { service.execute }.to raise_error(StandardError, 'trigger')
      end

      context 'when the webhooks raise' do
        let!(:hook) { create(:project_hook, project: project, pipeline_events: true) }

        before do
          allow(pipeline.project).to receive(:execute_hooks).and_raise(StandardError, 'webhooks')
        end

        it 'is queued first, so a webhook error does not skip it' do
          expect(fix_loop_worker).to receive(:queue_for).with(pipeline)

          expect { service.execute }.to raise_error(StandardError, 'webhooks')
        end
      end

      context 'when queueing it raises' do
        let(:error) { StandardError.new('fix loop') }
        let!(:hook) { create(:project_hook, project: project, pipeline_events: true) }

        before do
          allow(fix_loop_worker).to receive(:queue_for).and_raise(error)
        end

        it 'tracks the error and still runs the webhooks and the flow triggers', :aggregate_failures do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, pipeline_id: pipeline.id)
          expect(pipeline.project).to receive(:execute_hooks).with(hook_data, described_class::HOOK_NAME)
          expect_flow_trigger_service_with_hook_data

          service.execute
        end
      end

      context 'when the pipeline failed in a project with a flow trigger on merge request events' do
        before do
          stub_licensed_features(ai_catalog: true)
          pipeline.update!(status: :failed)
          create(:ai_flow_trigger, project: project, event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]])
        end

        it 'queues the job for the pipeline' do
          expect(fix_loop_worker).to receive(:perform_async).with(pipeline.id)

          service.execute
        end
      end
    end
  end
end
