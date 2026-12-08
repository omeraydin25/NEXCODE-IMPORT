# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::Concerns::WorkflowEventTracking, feature_category: :duo_agent_platform do
  let(:test_class) do
    Class.new do
      include Ai::DuoWorkflows::Concerns::WorkflowEventTracking

      public :track_workflow_event
    end
  end

  let(:instance) { test_class.new }

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, :with_namespace) }

  describe '#track_workflow_event' do
    subject(:track_workflow_event) { instance.track_workflow_event('agent_platform_session_created', workflow) }

    context 'with a project-level workflow' do
      let_it_be(:workflow) { create(:duo_workflows_workflow, project: project, user: user) }

      it 'scopes the event to the project and its namespace' do
        expect { track_workflow_event }.to trigger_internal_events('agent_platform_session_created')
          .with(category: 'InternalEventTracking',
            user: user,
            project: project,
            namespace: project.namespace,
            additional_properties: {
              label: workflow.workflow_definition,
              value: workflow.id,
              property: workflow.environment
            }
          )
      end

      it 'adds additional properties to the event' do
        expect do
          instance.track_workflow_event('agent_platform_session_created', workflow,
            additional_properties: { mcp_client_name: 'claude-code' })
        end.to trigger_internal_events('agent_platform_session_created')
          .with(category: 'InternalEventTracking',
            user: user,
            project: project,
            namespace: project.namespace,
            additional_properties: {
              label: workflow.workflow_definition,
              value: workflow.id,
              property: workflow.environment,
              mcp_client_name: 'claude-code'
            }
          )
      end

      context 'when tracking agent_platform_session_resumed' do
        context 'for a pipeline workflow', :freeze_time do
          let(:pipeline_workflow) do
            create(:duo_workflows_workflow, project: project, user: user, environment: :web)
          end

          context 'with a previous workload' do
            let(:created_at) { 15.seconds.ago }
            let(:workload) { create(:ci_workload, project: project, created_at: created_at) }

            before do
              create(:duo_workflows_workload, workflow: pipeline_workflow, workload: workload, project: project)
            end

            it 'includes resume_duration_seconds in additional_properties' do
              expect do
                instance.track_workflow_event('agent_platform_session_resumed', pipeline_workflow)
              end.to trigger_internal_events('agent_platform_session_resumed')
                .with(category: 'InternalEventTracking',
                  user: user,
                  project: project,
                  namespace: project.namespace,
                  additional_properties: {
                    label: pipeline_workflow.workflow_definition,
                    value: pipeline_workflow.id,
                    property: pipeline_workflow.environment,
                    resume_duration_seconds: 15.0
                  }
                )
            end

            context 'when workload created_at is in the future' do
              let(:created_at) { 5.seconds.from_now }

              it 'clamps resume_duration_seconds to 0.0' do
                expect do
                  instance.track_workflow_event('agent_platform_session_resumed', pipeline_workflow)
                end.to trigger_internal_events('agent_platform_session_resumed')
                  .with(category: 'InternalEventTracking',
                    user: user,
                    project: project,
                    namespace: project.namespace,
                    additional_properties: {
                      label: pipeline_workflow.workflow_definition,
                      value: pipeline_workflow.id,
                      property: pipeline_workflow.environment,
                      resume_duration_seconds: 0.0
                    }
                  )
              end
            end
          end

          context 'when last_workload is nil' do
            it 'omits resume_duration_seconds from additional_properties' do
              expect do
                instance.track_workflow_event('agent_platform_session_resumed', pipeline_workflow)
              end.to trigger_internal_events('agent_platform_session_resumed')
                .with(category: 'InternalEventTracking',
                  user: user,
                  project: project,
                  namespace: project.namespace,
                  additional_properties: {
                    label: pipeline_workflow.workflow_definition,
                    value: pipeline_workflow.id,
                    property: pipeline_workflow.environment
                  }
                )
            end
          end

          context 'when an error is raised during duration lookup' do
            let(:error) { StandardError.new('database error') }

            before do
              allow(pipeline_workflow).to receive(:last_workload).and_raise(error)
            end

            it 'tracks the exception and omits resume_duration_seconds without raising' do
              expect(Gitlab::ErrorTracking).to receive(:track_exception)
                .with(error, workflow_id: pipeline_workflow.id)

              expect do
                instance.track_workflow_event('agent_platform_session_resumed', pipeline_workflow)
              end.to trigger_internal_events('agent_platform_session_resumed')
                .with(category: 'InternalEventTracking',
                  user: user,
                  project: project,
                  namespace: project.namespace,
                  additional_properties: {
                    label: pipeline_workflow.workflow_definition,
                    value: pipeline_workflow.id,
                    property: pipeline_workflow.environment
                  }
                )
            end
          end
        end

        context 'for a non-pipeline workflow' do
          let(:non_pipeline_workflow) do
            create(:duo_workflows_workflow, project: project, user: user, environment: :ide)
          end

          it 'omits resume_duration_seconds from additional_properties' do
            expect do
              instance.track_workflow_event('agent_platform_session_resumed', non_pipeline_workflow)
            end.to trigger_internal_events('agent_platform_session_resumed')
              .with(category: 'InternalEventTracking',
                user: user,
                project: project,
                namespace: project.namespace,
                additional_properties: {
                  label: non_pipeline_workflow.workflow_definition,
                  value: non_pipeline_workflow.id,
                  property: non_pipeline_workflow.environment
                }
              )
          end
        end
      end
    end

    context 'with a namespace-level workflow' do
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:workflow) { create(:duo_workflows_workflow, project: nil, namespace: subgroup, user: user) }

      %w[
        agent_platform_session_created
        agent_platform_session_started
        agent_platform_session_resumed
        agent_platform_session_stopped
        agent_platform_session_dropped
        agent_platform_session_finished
      ].each do |event_name|
        it "scopes #{event_name} to the workflow namespace" do
          expect { instance.track_workflow_event(event_name, workflow) }.to trigger_internal_events(event_name)
            .with(category: 'InternalEventTracking',
              user: user,
              project: nil,
              namespace: subgroup,
              additional_properties: {
                label: workflow.workflow_definition,
                value: workflow.id,
                property: workflow.environment
              }
            )
        end
      end

      it 'passes the workflow namespace to AiTracking' do
        expect(Gitlab::Tracking::AiTracking).to receive(:track_event)
          .with('agent_platform_session_created', hash_including(user: user, project: nil, namespace: subgroup))
          .and_call_original

        track_workflow_event
      end
    end
  end
end
