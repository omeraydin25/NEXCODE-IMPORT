# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::EventTriggerService, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:current_user) { create(:user, developer_of: project) }

  let(:data) { { user: { id: current_user.id } } }
  let(:event) { :pipeline_hooks }

  subject(:execute) do
    described_class.new(project: project, current_user: current_user, event: event, data: data).execute
  end

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)

    if current_user
      allow(current_user).to receive(:allowed_to_use?)
        .with(:duo_agent_platform, root_namespace: project.root_ancestor).and_return(true)
    end
  end

  describe '#execute' do
    context 'with flow triggers' do
      let_it_be_with_reload(:flow_triggers) do
        Array.new(2) do
          create(:ai_flow_trigger, project: project,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
        end
      end

      it 'initializes RunService with expected arguments' do
        run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
        flow_triggers.each do |flow_trigger|
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(project: project, current_user: current_user, flow_trigger: flow_trigger, resource: nil,
              parent_workflow: nil)
            .and_return(run_service)
        end

        execute
      end

      it 'executes RunService with expected arguments' do
        run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
        allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        expect(run_service).to receive(:execute).twice.with({ input: data.to_json, event: event })

        execute
      end

      context 'when one trigger raises' do
        it 'runs the later triggers and tracks the error', :aggregate_failures do
          pipeline = create(:ci_pipeline, project: project)
          data[:object_attributes] = { id: pipeline.id }

          executed_ids = []
          allow(::Ai::FlowTriggers::RunService).to receive(:new) do |flow_trigger:, **_|
            run_service = instance_double(::Ai::FlowTriggers::RunService)
            allow(run_service).to receive(:execute) do
              executed_ids << flow_trigger.id
              raise StandardError, 'boom' if executed_ids.size == 1
            end
            run_service
          end

          expect(Gitlab::ErrorTracking).to receive(:track_exception).once do |error, extra|
            expect(error).to be_a(StandardError)
            expect(error.message).to eq('boom')
            expect(extra).to eq(
              flow_trigger_id: executed_ids.first,
              project_id: project.id,
              resource_id: pipeline.id
            )
          end

          expect { execute }.not_to raise_error
          expect(executed_ids.size).to eq(2)
        end

        it 'tracks a filter raise and still runs the later triggers', :aggregate_failures do
          evaluations = 0
          raised_trigger_id = nil

          allow(::Ai::FlowTriggers::FilterEvaluator).to receive(:new).and_wrap_original do |method, **kwargs|
            evaluator = method.call(**kwargs)
            allow(evaluator).to receive(:allowed?) do
              evaluations += 1
              if evaluations == 1
                raised_trigger_id = kwargs[:flow_trigger].id
                raise StandardError, 'filter boom'
              end

              true
            end
            evaluator
          end

          run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
          expect(::Ai::FlowTriggers::RunService).to receive(:new).once.and_return(run_service)
          expect(run_service).to receive(:execute).once

          expect(Gitlab::ErrorTracking).to receive(:track_exception).once.with(
            an_instance_of(StandardError).and(having_attributes(message: 'filter boom')),
            flow_trigger_id: a_kind_of(Integer),
            project_id: project.id,
            resource_id: nil
          ) do |_error, extra|
            expect(extra[:flow_trigger_id]).to eq(raised_trigger_id)
          end

          expect { execute }.not_to raise_error
        end
      end

      context 'with a parent workflow' do
        let_it_be(:parent_workflow) { create(:duo_workflows_workflow, project: project, user: current_user) }

        subject(:execute) do
          described_class.new(
            project: project, current_user: current_user, event: event, data: data, parent_workflow: parent_workflow
          ).execute
        end

        it 'passes the parent workflow to RunService' do
          run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
          allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

          execute

          expect(::Ai::FlowTriggers::RunService).to have_received(:new)
            .with(hash_including(parent_workflow: parent_workflow)).twice
        end
      end

      context 'when a flow trigger is inactive' do
        before do
          flow_triggers.first.update!(active: false)
        end

        it 'runs only the active trigger' do
          run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(project: project, current_user: current_user, flow_trigger: flow_triggers.second, resource: nil,
              parent_workflow: nil)
            .and_return(run_service)

          execute
        end
      end

      context 'when the current user is not permitted to trigger AI flows' do
        let(:current_user) { create(:user, reporter_of: project) }

        it 'does not initialize RunService' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          execute
        end
      end

      context 'when the current user is nil' do
        let(:current_user) { nil }
        let(:data) { {} }

        it 'does not initialize RunService' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          execute
        end
      end

      context 'when hook data contains a pipeline id' do
        let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
        let(:data) { { user: { id: current_user.id }, object_attributes: { id: pipeline.id } } }

        it 'passes the pipeline as resource to RunService' do
          run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
          flow_triggers.each do |flow_trigger|
            expect(::Ai::FlowTriggers::RunService).to receive(:new)
              .with(project: project, current_user: current_user, flow_trigger: flow_trigger, resource: pipeline,
                parent_workflow: nil)
              .and_return(run_service)
          end

          execute
        end

        context 'when the event is not pipeline_hooks' do
          let_it_be(:flow_triggers) do
            Array.new(2) do
              create(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]])
            end
          end

          let(:event) { :mention }

          it 'passes nil as resource' do
            run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
            flow_triggers.each do |flow_trigger|
              expect(::Ai::FlowTriggers::RunService).to receive(:new)
                .with(project: project, current_user: current_user, flow_trigger: flow_trigger, resource: nil,
                  parent_workflow: nil)
                .and_return(run_service)
            end

            execute
          end
        end
      end

      it 'skips triggers when the filter evaluates to false' do
        flow_triggers.each do |flow_trigger|
          flow_trigger.update!(filter: {
            event.to_s => {
              'rules' => [
                { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'failed' }
              ],
              'match' => 'all'
            }
          })
        end

        run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
        allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(::Gitlab::FilterEvaluator).to receive(:evaluate).and_return(false)
        expect(run_service).not_to receive(:execute)

        execute
      end

      it 'runs triggers when the filter evaluates to true' do
        data[:object_attributes] = { status: 'failed' }

        flow_triggers.each do |flow_trigger|
          flow_trigger.update!(filter: {
            event.to_s => {
              'rules' => [
                { 'field' => 'object_attributes.status', 'operator' => 'eq', 'value' => 'failed' }
              ],
              'match' => 'all'
            }
          })
        end

        run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
        allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(::Gitlab::FilterEvaluator).to receive(:evaluate).and_return(true)
        expect(run_service).to receive(:execute).twice.with({ input: data.to_json, event: event })

        execute
      end

      context 'when a flow trigger has a foundational flow precondition' do
        let_it_be(:failed_pipeline) { create(:ci_pipeline, :failed, project: project) }
        let_it_be(:item) { create(:ai_catalog_flow, :public, foundational_flow_reference: 'fix_pipeline/v1') }
        let_it_be(:item_consumer) do
          create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)
        end

        let_it_be(:precondition_trigger) do
          create(:ai_flow_trigger,
            :for_catalog_consumer,
            project: project,
            ai_catalog_item_consumer: item_consumer,
            event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
        end

        it 'skips triggers when the precondition is not met' do
          data[:object_attributes] = { id: failed_pipeline.id }

          run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
          allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

          execute

          expect(::Ai::FlowTriggers::RunService).not_to have_received(:new)
            .with(hash_including(flow_trigger: precondition_trigger))
        end

        it 'runs triggers when the precondition is met' do
          data[:object_attributes] = { id: failed_pipeline.id, status: 'failed' }

          run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
          allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

          execute

          expect(::Ai::FlowTriggers::RunService).to have_received(:new)
            .with(hash_including(flow_trigger: precondition_trigger))
        end

        context 'when the pipeline is in an intermediate state due to job retries' do
          let_it_be(:running_pipeline) { create(:ci_pipeline, :running, project: project) }

          it 'skips fix_pipeline/v1 flow triggers' do
            data[:object_attributes] = { id: running_pipeline.id, status: 'failed' }

            run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
            allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

            execute

            expect(::Ai::FlowTriggers::RunService).not_to have_received(:new)
              .with(hash_including(flow_trigger: precondition_trigger))
          end
        end

        context 'when the pipeline may be stale' do
          let(:data) do
            { user: { id: current_user.id }, object_attributes: { id: pipeline.id, status: 'failed' } }
          end

          shared_examples 'triggering the fix_pipeline flow' do
            it 'runs fix_pipeline/v1 flow triggers' do
              run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
              allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

              execute

              expect(::Ai::FlowTriggers::RunService).to have_received(:new)
                .with(hash_including(flow_trigger: precondition_trigger))
            end
          end

          shared_examples 'skipping the fix_pipeline flow' do
            it 'skips fix_pipeline/v1 flow triggers' do
              run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
              allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

              execute

              expect(::Ai::FlowTriggers::RunService).not_to have_received(:new)
                .with(hash_including(flow_trigger: precondition_trigger))
            end
          end

          context 'when the pipeline is associated with a merge request' do
            let_it_be(:merge_request) { create(:merge_request, source_project: project) }
            let(:ref) { merge_request.source_branch }
            let(:head_sha) { merge_request.diff_head_sha }
            let(:other_sha) { 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa' }

            context 'when the pipeline is a detached merge request pipeline' do
              context 'and it ran against the current source branch head' do
                let(:pipeline) do
                  create(:ci_pipeline, :failed, project: project, merge_request: merge_request, ref: ref, sha: head_sha)
                end

                it_behaves_like 'triggering the fix_pipeline flow'
              end

              context 'and a newer commit exists on the source branch' do
                let(:pipeline) do
                  create(:ci_pipeline, :failed, project: project, merge_request: merge_request,
                    ref: ref, sha: other_sha)
                end

                it_behaves_like 'skipping the fix_pipeline flow'
              end
            end

            context 'when the pipeline is a merged results pipeline' do
              # For merged results pipelines the source branch head is carried in source_sha.
              context 'and it ran against the current source branch head' do
                let(:pipeline) do
                  create(:ci_pipeline, :failed, project: project, merge_request: merge_request,
                    ref: ref, sha: other_sha, source_sha: head_sha, target_sha: other_sha)
                end

                it_behaves_like 'triggering the fix_pipeline flow'
              end

              context 'and a newer commit exists on the source branch' do
                let(:pipeline) do
                  create(:ci_pipeline, :failed, project: project, merge_request: merge_request,
                    ref: ref, sha: other_sha, source_sha: other_sha, target_sha: other_sha)
                end

                it_behaves_like 'skipping the fix_pipeline flow'
              end
            end
          end

          context 'when the pipeline is not associated with a merge request' do
            let(:pipeline) { create(:ci_pipeline, :failed, project: project) }

            it_behaves_like 'triggering the fix_pipeline flow'
          end
        end

        context 'when fix_pipeline_gradual_trigger_group is disabled for the group' do
          before do
            stub_feature_flags(fix_pipeline_gradual_trigger_group: false)
          end

          it 'runs fix_pipeline/v1 flow triggers without gradual rollout' do
            data[:object_attributes] = { id: failed_pipeline.id, status: 'failed' }

            run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
            allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

            execute

            expect(::Ai::FlowTriggers::RunService).to have_received(:new)
              .with(hash_including(flow_trigger: precondition_trigger))
          end
        end

        context 'when fix_pipeline_gradual_trigger_group is enabled for the group' do
          before do
            stub_feature_flags(fix_pipeline_gradual_trigger_group: project.root_group)
          end

          context 'when fix_pipeline_gradual_trigger_gate is disabled' do
            before do
              stub_feature_flags(fix_pipeline_gradual_trigger_gate: false)
            end

            it 'skips fix_pipeline/v1 flow triggers' do
              data[:object_attributes] = { id: failed_pipeline.id, status: 'failed' }

              run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
              allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

              execute

              expect(::Ai::FlowTriggers::RunService).not_to have_received(:new)
                .with(hash_including(flow_trigger: precondition_trigger))
            end
          end

          context 'when fix_pipeline_gradual_trigger_gate is enabled' do
            before do
              stub_feature_flags(fix_pipeline_gradual_trigger_gate: true)
            end

            it 'runs fix_pipeline/v1 flow triggers' do
              data[:object_attributes] = { id: failed_pipeline.id, status: 'failed' }

              run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
              allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)

              execute

              expect(::Ai::FlowTriggers::RunService).to have_received(:new)
                .with(hash_including(flow_trigger: precondition_trigger))
            end
          end
        end
      end
    end

    context 'with no matching flow trigger' do
      let_it_be(:flow_trigger) do
        create(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:mention]])
      end

      it 'does not initialize RunService' do
        expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

        execute
      end
    end

    context 'with an inherited group trigger' do
      let_it_be(:group) { project.group }
      let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
      let_it_be(:inherited_trigger) do
        create(:ai_flow_trigger, :for_inheritance_consumer,
          group: group,
          ai_catalog_item_consumer: inheritance_consumer,
          event_types: [::Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]])
      end

      it 'initializes RunService for the inherited trigger' do
        run_service = instance_double(::Ai::FlowTriggers::RunService, execute: nil)
        expect(::Ai::FlowTriggers::RunService).to receive(:new).with(
          hash_including(flow_trigger: inherited_trigger)
        ).and_return(run_service)

        execute
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(ai_catalog_group_inherited_consumers: false)
        end

        it 'does not initialize RunService for the inherited trigger' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          execute
        end
      end
    end

    context 'with a webhook event type' do
      let_it_be(:merge_request) { create(:merge_request, source_project: project) }
      let_it_be(:issue) { create(:issue, project: project) }
      let_it_be(:other_project_merge_request) { create(:merge_request) }

      let(:run_service) { instance_double(::Ai::FlowTriggers::RunService, execute: nil) }

      before do
        create(:ai_flow_trigger, project: project, event_types: [::Ai::FlowTrigger::EVENT_TYPES[event]])
        allow(::Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
      end

      shared_examples 'passing the resource to RunService' do
        it 'passes the resource' do
          execute

          expect(::Ai::FlowTriggers::RunService).to have_received(:new).with(hash_including(resource: resource))
        end
      end

      context 'for merge_request_hooks' do
        let(:event) { :merge_request_hooks }
        let(:data) { { user: { id: current_user.id }, object_attributes: { id: merge_request.id } } }

        it_behaves_like 'passing the resource to RunService' do
          let(:resource) { merge_request }
        end

        it 'passes the payload as the run input' do
          execute

          expect(run_service).to have_received(:execute).with({ input: data.to_json, event: :merge_request_hooks })
        end

        context 'when the merge request belongs to another project' do
          let(:data) { { user: { id: current_user.id }, object_attributes: { id: other_project_merge_request.id } } }

          it_behaves_like 'passing the resource to RunService' do
            let(:resource) { nil }
          end
        end
      end

      context 'for issue_hooks' do
        let(:event) { :issue_hooks }
        let(:data) { { user: { id: current_user.id }, object_attributes: { id: issue.id } } }

        it_behaves_like 'passing the resource to RunService' do
          let(:resource) { issue }
        end
      end

      context 'for note_hooks' do
        let(:event) { :note_hooks }
        let(:data) { { user: { id: current_user.id }, object_attributes: { id: note.id } } }

        context 'with a note on a merge request' do
          let(:note) { create(:note_on_merge_request, noteable: merge_request, project: project) }

          it_behaves_like 'passing the resource to RunService' do
            let(:resource) { merge_request }
          end
        end

        context 'with a note on an issue' do
          let(:note) { create(:note_on_issue, noteable: issue, project: project) }

          it_behaves_like 'passing the resource to RunService' do
            let(:resource) { issue }
          end
        end

        context 'when the note belongs to another project' do
          let(:note) do
            create(:note_on_merge_request, noteable: other_project_merge_request,
              project: other_project_merge_request.project)
          end

          it_behaves_like 'passing the resource to RunService' do
            let(:resource) { nil }
          end
        end

        context 'with a note on a commit' do
          let(:note) { create(:note_on_commit, project: project) }

          it_behaves_like 'passing the resource to RunService' do
            let(:resource) { nil }
          end
        end
      end

      context 'for wiki_page_hooks' do
        let(:event) { :wiki_page_hooks }
        let(:data) { { user: { id: current_user.id }, object_attributes: { id: issue.id } } }

        it_behaves_like 'passing the resource to RunService' do
          let(:resource) { nil }
        end
      end
    end
  end
end
