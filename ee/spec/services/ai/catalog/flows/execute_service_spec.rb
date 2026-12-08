# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::ExecuteService, :aggregate_failures, feature_category: :ai_catalog_curation do
  include Ai::Catalog::TestHelpers

  let_it_be_with_reload(:developer) { create(:user) }
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:flow_owner_project) { create(:project, group: group, developers: developer) }
  let_it_be_with_reload(:flow) { create(:ai_catalog_flow, :public, project: flow_owner_project) }
  let_it_be(:user_prompt) { nil }
  let_it_be_with_reload(:another_project) { create(:project, group: group) }
  let_it_be_with_reload(:item_enabled_project) { create(:project, :repository, group: group, developers: developer) }
  let_it_be_with_reload(:service_account) { create(:user, :service_account) }
  let_it_be_with_reload(:flow_version) do
    item_version = flow.latest_version
    item_version.update!(release_date: 1.hour.ago)
    item_version
  end

  let(:ai_catalog_item_consumer) do
    create(:ai_catalog_item_consumer, item: flow, project: item_enabled_project, pinned_version_prefix: nil)
  end

  let(:service_params) do
    {
      item_consumer: ai_catalog_item_consumer,
      event_type: 'manual',
      execute_workflow: true,
      user_prompt: user_prompt,
      service_account: service_account
    }
  end

  let(:expected_flow_config) do
    flow_version.definition.except('yaml_definition')
  end

  let(:current_user) { developer }
  let(:project) { ai_catalog_item_consumer.project }

  let(:service) do
    described_class.new(
      project: project,
      current_user: current_user,
      params: service_params
    )
  end

  before_all do
    item_enabled_project.add_member(service_account, Gitlab::Access::DEVELOPER)
  end

  before do
    enable_ai_catalog
    # The precondition check runs on by default; make the factory project look runner-ready.
    stub_duo_runner_available(true)
  end

  describe '#execute' do
    subject(:execute) { service.execute }

    shared_examples 'returns error response' do |expected_message|
      it 'returns an error service response' do
        result = execute

        expect(result).to be_error
        expect(result.message).to match_array(expected_message)
      end
    end

    context 'when user lack permission' do
      let(:current_user) { create(:user).tap { |user| item_enabled_project.add_reporter(user) } }

      it_behaves_like 'returns error response', 'You have insufficient permissions'

      context 'when the catalog item is not accessible to the project' do
        let(:project) { another_project }

        before do
          project.add_maintainer(current_user)
        end

        it_behaves_like 'returns error response', 'You have insufficient permissions'
      end
    end

    context 'when current_user is nil' do
      let(:current_user) { nil }

      it_behaves_like 'returns error response', 'You have insufficient permissions'
    end

    context 'when item_consumer is inherited from the top-level group' do
      let(:ai_catalog_item_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group, item: flow) }
      let(:project) { item_enabled_project }
      let(:service_params) do
        super().merge({ execute_workflow: false, service_account: ai_catalog_item_consumer.service_account })
      end

      context 'when user is a developer of the project but not a member of the group' do
        it 'returns a success response' do
          expect(execute).to be_success
        end

        it 'does not add the service account to the project, as no workflow is started' do
          expect(::Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

          execute
        end
      end

      context 'when user is a reporter of the project' do
        let(:current_user) { create(:user, reporter_of: item_enabled_project) }

        it_behaves_like 'returns error response', 'You have insufficient permissions'

        context 'when starting a workflow' do
          let(:service_params) { super().merge({ execute_workflow: true }) }

          it 'does not add the service account to the project' do
            expect(::Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

            expect(execute).to be_error
          end
        end
      end
    end

    context 'when item_consumer is nil' do
      let(:service_params) { super().merge({ item_consumer: nil }) }

      it_behaves_like 'returns error response', 'Item consumer is required'
    end

    context 'when item_consumer is not associated with a flow' do
      before do
        allow(ai_catalog_item_consumer).to receive(:item).and_return(nil)
      end

      it_behaves_like 'returns error response', 'Item consumer must be associated with a flow'
    end

    context 'when item_consumer is associated with an agent instead of a flow' do
      before do
        ai_catalog_item_consumer.update!(item: create(:ai_catalog_agent))
      end

      it_behaves_like 'returns error response', 'Item must be a flow type'
    end

    context 'when flow version cannot be resolved from the pinned version' do
      before do
        ai_catalog_item_consumer.update!(pinned_version_prefix: '99.99.99')
        allow(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
      end

      it_behaves_like 'returns error response', 'You have insufficient permissions'
    end

    context 'when flow version is in draft state' do
      before do
        allow(flow).to receive(:resolve_version).and_return(flow_version)
        allow(flow_version).to receive(:release_date).and_return(nil)
      end

      it_behaves_like 'returns error response', 'You have insufficient permissions'
    end

    context 'when event_type is nil' do
      let(:service_params) { super().merge({ event_type: nil }) }

      it_behaves_like 'returns error response', 'Trigger event type is required'
    end

    context 'when execute_workflow is false' do
      let(:service_params) { super().merge({ execute_workflow: false }) }

      it_behaves_like 'prevents CI pipeline creation for Duo Workflow' do
        subject { execute }
      end

      it 'does not call execute_workflow_service' do
        expect(::Ai::Catalog::ExecuteWorkflowService).not_to receive(:new)

        result = execute
        parsed_yaml = YAML.safe_load(result.payload[:flow_config], aliases: true)

        expect(result).to be_success
        expect(parsed_yaml).to eq(expected_flow_config)
      end

      it_behaves_like 'initializes Ai::Catalog::Logger but does not log to it' do
        subject { execute }
      end
    end

    context 'when flow is properly executed' do
      let(:oauth_token) do
        { oauth_access_token: instance_double(Doorkeeper::AccessToken, plaintext_token: '***********') }
      end

      let(:workflow_service_token) do
        { token: 'workflow_token', expires_at: 1.hour.from_now }
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :ai_catalog_flows).and_return(true)
        allow(current_user).to receive(:allowed_to_use?).and_return(true)
        project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)
        allow_next_instance_of(Ai::UsageQuotaService) do |instance|
          allow(instance).to receive(:execute).and_return(
            ServiceResponse.success
          )
        end

        allow_next_instance_of(::Ai::DuoWorkflows::WorkflowContextGenerationService) do |service|
          allow(service).to receive_messages(
            generate_oauth_token_with_composite_identity_support:
              ServiceResponse.success(payload: oauth_token),
            generate_workflow_token:
              ServiceResponse.success(payload: workflow_service_token)
          )
        end
      end

      it 'provides a success response containing workflow and flow details' do
        expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
          current_user,
          hash_including(
            json_config: be_a(Hash),
            container: project,
            goal: flow.description
          )
        ).and_call_original

        result = execute
        parsed_yaml = YAML.safe_load(result.payload[:flow_config], aliases: true)

        expect(result).to be_success
        expect(parsed_yaml).to eq(expected_flow_config)
        expect(result.payload[:workflow]).to eq(Ai::DuoWorkflows::Workflow.last)
        expect(result.payload[:workload_id]).to eq(Ci::Workloads::Workload.last.id)
      end

      it 'triggers trigger_ai_catalog_item', :clean_gitlab_redis_shared_state do
        stub_event_properties_builder

        expect { execute }
          .to trigger_internal_events('trigger_ai_catalog_item')
          .with(
            user: current_user,
            project: project,
            additional_properties: stubbed_event_properties.merge(
              label: flow.item_type,
              property: 'manual',
              value: flow.id
            )
          )
          .and increment_usage_metrics(
            'counts.count_total_trigger_ai_catalog_item_weekly',
            'counts.count_total_trigger_ai_catalog_item_monthly',
            'counts.count_total_trigger_ai_catalog_item'
          )
      end

      it 'logs to Ai::Catalog::Logger' do
        mock_logger = Ai::Catalog::Logger.build

        expect(Ai::Catalog::Logger).to receive(:build).and_return(mock_logger)
        expect(mock_logger).to receive(:context).with(klass: described_class.name).and_call_original
        expect(mock_logger).to receive(:context).with(
          consumer: ai_catalog_item_consumer,
          item: ai_catalog_item_consumer.item,
          version: flow_version
        ).and_call_original
        expect(mock_logger).to receive(:info).with(message: 'Flow executed')

        execute
      end

      context 'when StageCheck :ai_catalog_flows is false' do
        before do
          allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :ai_catalog_flows).and_return(false)
        end

        it 'does not trigger the flow' do
          expect(execute).to be_error
        end
      end

      context 'when catalog item flow is triggered by a different event' do
        let(:service_params) do
          super().merge(event_type: 'mention')
        end

        it 'triggers trigger_ai_catalog_item with the event', :clean_gitlab_redis_shared_state do
          stub_event_properties_builder

          expect { execute }
            .to trigger_internal_events('trigger_ai_catalog_item')
            .with(
              user: current_user,
              project: project,
              additional_properties: stubbed_event_properties.merge(
                label: flow.item_type,
                property: 'mention',
                value: flow.id
              )
            )
            .and increment_usage_metrics(
              'counts.count_total_trigger_ai_catalog_item_weekly',
              'counts.count_total_trigger_ai_catalog_item_monthly',
              'counts.count_total_trigger_ai_catalog_item'
            )
        end
      end

      it_behaves_like 'creates CI pipeline for Duo Workflow execution' do
        subject { execute }
      end

      context 'when user is not member of the project that owns the flow while has permissions where item is enabled' do
        let(:current_user) { create(:user).tap { |user| project.add_developer(user) } }

        it_behaves_like 'creates CI pipeline for Duo Workflow execution' do
          subject { execute }
        end
      end

      context 'when workflow execution process fails' do
        let(:execute_workflow_service) { instance_double(::Ai::Catalog::ExecuteWorkflowService) }

        before do
          allow(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).and_return(execute_workflow_service)
          allow(execute_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.error(message: Array('Workflow execution failed')))
        end

        it_behaves_like 'returns error response', 'Workflow execution failed'
      end

      context 'when user_prompt is specified' do
        let(:service_params) { super().merge({ user_prompt: "test input" }) }

        it 'passes user_prompt as goal to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(
              json_config: be_a(Hash),
              container: project,
              goal: "test input"
            )
          ).and_call_original

          result = execute
          parsed_yaml = YAML.safe_load(result.payload[:flow_config], aliases: true)

          expect(result).to be_success
          expect(parsed_yaml).to eq(expected_flow_config)
        end
      end

      context 'when workflow_attributes are specified' do
        let(:workflow_attributes) { { image: 'ruby:3.3', source_type: 'slack' } }
        let(:service_params) { super().merge(workflow_attributes: workflow_attributes) }

        it 'passes them to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(workflow_attributes: workflow_attributes)
          ).and_return(
            instance_double(
              ::Ai::Catalog::ExecuteWorkflowService,
              execute: ServiceResponse.success(payload: { workflow: nil, workload_id: 1, flow_config: '{}' })
            )
          )

          expect(execute).to be_success
        end
      end

      context 'when messaging_callback_context is specified' do
        let(:callback_context) { { 'adapter' => 'webhook', 'hook_id' => 42 } }
        let(:service_params) { super().merge({ messaging_callback_context: callback_context }) }

        it 'passes messaging_callback_context to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(messaging_callback_context: callback_context)
          ).and_call_original

          expect(execute).to be_success
        end
      end

      context 'when trigger metadata is specified' do
        let(:service_params) do
          super().merge(trigger_source: :scheduled, trigger_flow_trigger_id: 123, trigger_flow_schedule_id: 456,
            trigger_event_type: :scheduled)
        end

        it 'passes trigger metadata through to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(trigger_source: :scheduled, trigger_flow_trigger_id: 123, trigger_flow_schedule_id: 456,
              trigger_event_type: :scheduled)
          ).and_call_original

          expect(execute).to be_success
        end
      end

      context 'when skip_title_generation is specified' do
        let(:service_params) { super().merge(skip_title_generation: true) }

        it 'passes skip_title_generation through to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(skip_title_generation: true)
          ).and_call_original

          expect(execute).to be_success
        end
      end

      context 'when a parent workflow is specified' do
        let(:parent_workflow) { build_stubbed(:duo_workflows_workflow) }
        let(:service_params) { super().merge(parent_workflow: parent_workflow) }

        it 'passes the parent workflow through to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(parent_workflow: parent_workflow)
          ).and_return(instance_double(::Ai::Catalog::ExecuteWorkflowService, execute: ServiceResponse.error(
            message: 'stop'
          )))

          execute
        end
      end

      context 'when source_type is specified' do
        let(:service_params) { super().merge({ source_type: :mcp }) }

        it 'passes source_type to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(source_type: :mcp)
          ).and_call_original

          expect(execute).to be_success
        end
      end

      context 'when source_type is omitted' do
        it 'leaves source_type nil rather than inventing one' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(source_type: nil)
          ).and_call_original

          expect(execute).to be_success
        end
      end

      context 'when flow is a foundational flow' do
        let(:flow) { create(:ai_catalog_item, :with_foundational_flow_reference, :public) }
        let(:resolved_flow_params) do
          {
            flow_config_id: 'fix_pipeline',
            flow_config_schema_version: 'v1',
            flow_version: '1.0.0'
          }
        end

        before do
          create(:ai_catalog_enabled_foundational_flow, :for_project,
            project: item_enabled_project,
            catalog_item: flow)
          flow.latest_version.update!(release_date: 1.hour.ago)
          allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
            .and_return(resolved_flow_params)
        end

        it 'returns the foundational_flow_reference' do
          expect(service.send(:fetch_flow_definition)).to eq('fix_pipeline/v1')
        end

        context 'when resuming a session' do
          let(:session_flow_params) do
            { flow_config_id: 'fix_pipeline', flow_config_schema_version: 'v1', flow_version: '1.0.4' }
          end

          let(:existing_workflow) do
            instance_double(::Ai::DuoWorkflows::Workflow, id: 1, ai_catalog_item_version: flow.latest_version,
              foundational_flow_params: session_flow_params)
          end

          let(:service_params) { super().merge(resume_context: { existing_workflow: existing_workflow }) }

          # The runtime reads the flow the session recorded (Runtimes::Ci#flow_config_params).
          it 'leaves the flow to the session instead of resolving it again' do
            expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to receive(:call)
            expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new)
              .with(current_user, hash_excluding(:flow_config_id, :flow_config_schema_version, :flow_version))
              .and_return(instance_double(::Ai::Catalog::ExecuteWorkflowService,
                execute: ServiceResponse.success(payload: { workflow: existing_workflow, workload_id: 1 })))

            service.execute
          end
        end

        describe 'source branch' do
          let(:service_params) { super().merge(user_prompt: '42') }
          let(:definition) { ::Ai::Catalog::FoundationalFlow.fix_pipeline_v1 }

          it 'falls back to the branch the flow resolves from the goal' do
            allow(definition).to receive(:resolve_source_branch_for)
              .with(project: item_enabled_project, goal: '42').and_return('resolved-branch')

            expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new)
              .with(current_user, hash_including(source_branch: 'resolved-branch')).and_call_original

            execute
          end

          context 'when the caller names a source branch' do
            let(:service_params) { super().merge(source_branch: 'explicit-branch') }

            it 'uses it without resolving one' do
              expect(definition).not_to receive(:resolve_source_branch_for)

              expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new)
                .with(current_user, hash_including(source_branch: 'explicit-branch')).and_call_original

              execute
            end
          end
        end

        it 'does not check run eligibility, which only gates triggered runs' do
          expect(::Ai::Catalog::FoundationalFlow.fix_pipeline_v1).not_to receive(:run_eligible?)

          expect(execute).to be_success
        end

        it 'returns successful response' do
          result = execute

          expect(result).to be_success
        end

        it 'passes resolved flow_definition to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(
              flow_definition: "fix_pipeline/v1"
            )
          ).and_call_original

          execute
        end

        it 'passes no inline flow config so the token is bound by flow_config_id only' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(json_config: nil, flow_config_id: 'fix_pipeline')
          ).and_call_original

          execute
        end

        it 'calls resolver with correct args and passes results to ExecuteWorkflowService' do
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
            .with('fix_pipeline/v1', ai_catalog_item_consumer.project, user: current_user, additional_context: nil)
            .and_return(resolved_flow_params)

          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(
              flow_config_id: 'fix_pipeline',
              flow_config_schema_version: 'v1',
              flow_version: '1.0.0'
            )
          ).and_call_original

          execute
        end

        context 'with additional context' do
          let(:additional_context) { [{ Category: 'code_review_context', Content: '{"depth":"standard"}' }] }
          let(:service_params) { super().merge(additional_context: additional_context) }

          # The run's token reads the same context, so the session must record the flow it picks.
          it 'resolves the flow with it' do
            expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call)
              .with('fix_pipeline/v1', ai_catalog_item_consumer.project, user: current_user,
                additional_context: additional_context)
              .and_return(resolved_flow_params)

            execute
          end
        end

        it 'passes nil as title to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(
              title: nil
            )
          ).and_call_original

          execute
        end

        context 'with a resource' do
          let(:resource) { build_stubbed(:merge_request, source_project: item_enabled_project) }
          let(:service_params) { super().merge(resource: resource) }

          it 'passes the resource to ExecuteWorkflowService' do
            expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
              current_user,
              hash_including(resource: resource)
            ).and_call_original

            execute
          end
        end
      end

      context 'when item_consumer is a group-level consumer (project is nil)' do
        let(:group_consumer) do
          create(:ai_catalog_item_consumer, item: flow, group: group, pinned_version_prefix: nil)
        end

        let(:service_params) { super().merge(item_consumer: group_consumer) }
        let(:project) { item_enabled_project }

        before do
          allow(service).to receive(:allowed?).and_return(true)
        end

        it 'passes the service project as container to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(container: item_enabled_project)
          ).and_call_original

          execute
        end
      end

      context 'when item_consumer is an inheritance consumer of the top-level group' do
        let(:inheritance_consumer) do
          create(:ai_catalog_item_consumer, :inheritance, item: flow, group: group, pinned_version_prefix: nil)
        end

        let(:service_params) { super().merge(item_consumer: inheritance_consumer) }
        let(:project) { item_enabled_project }

        it 'executes the flow in the service project' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(container: item_enabled_project)
          ).and_call_original

          expect(execute).to be_success
        end

        it 'does not add a service account other than the inheritance consumer service account' do
          expect(::Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

          expect(execute).to be_success
        end

        context 'when the service account is not yet a member of the project' do
          let(:inherited_service_account) { inheritance_consumer.service_account }

          let(:service_params) { super().merge(service_account: inherited_service_account) }

          it 'passes the consumer, service account and project to the add service' do
            expect(::Ai::Catalog::AddInheritedServiceAccountToProjectService).to receive(:new).with(
              item_consumer: inheritance_consumer, service_account: inherited_service_account,
              project: item_enabled_project, current_user: current_user
            ).and_call_original

            execute
          end

          it 'adds the service account to the project before starting the workflow' do
            expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).and_wrap_original do |original, *args|
              expect(item_enabled_project.team.member?(inherited_service_account)).to be(true)

              original.call(*args)
            end

            expect(execute).to be_success
          end

          context 'when adding the service account fails' do
            before do
              allow_next_instance_of(::Ai::Catalog::AddServiceAccountToProjectService) do |add_service|
                allow(add_service).to receive(:execute)
                  .and_return(ServiceResponse.error(message: 'lock failed', reason: :failed_to_obtain_lock))
              end
            end

            it 'still tries to start the workflow' do
              expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).and_call_original

              execute
            end
          end
        end
      end

      context 'when item_consumer is a direct consumer of the project' do
        it 'does not add the service account to the project' do
          expect(::Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

          expect(execute).to be_success
        end
      end

      context 'when flow is not a foundational flow' do
        before do
          allow(ai_catalog_item_consumer.item).to receive(:foundational_flow_reference).and_return(nil)
        end

        it 'returns full flow_config for regular flows' do
          result = execute
          expect(service.send(:foundational_flow?)).to be false

          parsed_yaml = YAML.safe_load(result.payload[:flow_config], aliases: true)
          expect(result).to be_success
          expect(parsed_yaml).to eq(expected_flow_config)
        end

        it 'does not pass flow_definition to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(
              flow_definition: nil,
              json_config: be_a(Hash)
            )
          ).and_call_original

          execute
        end

        it 'returns nil for fetch_flow_definition' do
          expect(service.send(:fetch_flow_definition)).to be_nil
        end

        it 'passes the flow name as title to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(
              title: flow.name
            )
          ).and_call_original

          execute
        end

        context 'when flow name exceeds title max length' do
          before do
            flow.update!(name: 'a' * (Ai::DuoWorkflows::Workflow::TITLE_MAX_LENGTH + 10))
          end

          it 'passes the full flow name without truncating' do
            expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
              current_user,
              hash_including(
                title: flow.name
              )
            ).and_call_original

            execute
          end
        end
      end

      context 'with source_branch and additional_context params' do
        let(:service_params) do
          super().merge({ source_branch: 'test-branch',
           additional_context: [{
             Category: "agent_user_environment",
             Content: "some content",
             Metadata: "{}"
           }] })
        end

        it 'calls ExecuteWorkflowService with source_branch and additional_context params' do
          expect(::Ai::Catalog::ExecuteWorkflowService)
            .to receive(:new).with(
              current_user,
              hash_including(source_branch: 'test-branch',
                additional_context: [{
                  Category: "agent_user_environment",
                  Content: "some content",
                  Metadata: "{}"
                }]
              )
            ).and_call_original

          execute
        end
      end

      context 'with merge_request_id param' do
        let(:service_params) { super().merge(merge_request_id: 123) }

        it 'passes merge_request_id to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(merge_request_id: 123)
          ).and_call_original

          execute
        end
      end

      context 'when resume_context is provided' do
        let(:existing_workflow) do
          instance_double(::Ai::DuoWorkflows::Workflow, id: 1, ai_catalog_item_version: flow_version)
        end

        let(:resume_context) do
          { existing_workflow: existing_workflow, human_approval: true, human_message: 'looks good' }
        end

        let(:service_params) { super().merge(resume_context: resume_context) }

        it 'passes resume_context to ExecuteWorkflowService' do
          expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
            current_user,
            hash_including(resume_context: resume_context)
          ).and_return(
            instance_double(
              ::Ai::Catalog::ExecuteWorkflowService,
              execute: ServiceResponse.success(payload: {
                workflow: existing_workflow, workload_id: 1, flow_config: '{}'
              })
            )
          )

          expect(execute).to be_success
        end

        context 'when the catalog flow has a newer version' do
          let(:original_flow_config) { flow_version.definition.except('yaml_definition') }

          before do
            create(:ai_catalog_flow_version, :released, item: flow, version: '2.0.0')
          end

          it 'resumes with the workflow original flow version' do
            expect(::Ai::Catalog::ExecuteWorkflowService).to receive(:new).with(
              current_user,
              hash_including(json_config: original_flow_config, item_version: flow_version)
            ).and_return(
              instance_double(
                ::Ai::Catalog::ExecuteWorkflowService,
                execute: ServiceResponse.success(payload: {
                  workflow: existing_workflow, workload_id: 1, flow_config: original_flow_config.to_yaml
                })
              )
            )

            expect(execute).to be_success
          end
        end
      end
    end
  end
end
