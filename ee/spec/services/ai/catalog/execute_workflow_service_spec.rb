# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ExecuteWorkflowService, :aggregate_failures, feature_category: :ai_catalog_curation do
  using RSpec::Parameterized::TableSyntax
  include Ai::Catalog::TestHelpers

  let_it_be_with_reload(:organization) { create(:common_organization) }
  let_it_be_with_reload(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group, organization: organization) }
  let_it_be_with_reload(:project) do
    create(:project, :repository, organization: organization, group: group, developers: user)
  end

  let_it_be_with_reload(:item) { create(:ai_catalog_item, project:) }
  let_it_be_with_reload(:item_enabled_project) { create(:project, :repository, developers: user) }
  let_it_be_with_reload(:service_account) { create(:user, :service_account) }
  let_it_be(:workflow_service_token, freeze: false) do
    { token: 'workflow_token', expires_at: 1.hour.from_now }
  end

  let(:oauth_token) do
    { oauth_access_token: instance_double(Doorkeeper::AccessToken, plaintext_token: 'token-12345') }
  end

  let(:json_config) do
    {
      'version' => 'v1',
      'environment' => 'ambient',
      'components' => [],
      'routers' => [],
      'flow' => []
    }
  end

  let(:goal) { 'Write a Ruby program that prints "Hello, World!"' }
  let(:container) { project }
  let(:flow_config_id) { nil }
  let(:params) do
    {
      json_config: json_config,
      container: container,
      goal: goal,
      service_account: service_account,
      flow_config_id: flow_config_id
    }
  end

  let(:service) { described_class.new(user, params) }
  let(:created_workflow) do
    create(:duo_workflows_workflow, :created, project: project, user: user, service_account: service_account)
  end

  before_all do
    project.add_member(service_account, Gitlab::Access::DEVELOPER)
    item_enabled_project.add_member(service_account, Gitlab::Access::DEVELOPER)
  end

  before do
    # Specs enable flags by default; pin the shipped fail-open background default.
    stub_feature_flags(duo_workflow_background_fail_closed: false)
    enable_ai_catalog
    # The precondition check runs on by default; make the factory project look runner-ready.
    stub_duo_runner_available(true)
    allow_next_instance_of(Ai::UsageQuotaService) do |instance|
      allow(instance).to receive(:execute).and_return(
        ServiceResponse.success
      )
    end
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
    project.project_setting.update!(duo_features_enabled: true, duo_remote_flows_enabled: true)

    allow_next_instance_of(::Ai::DuoWorkflows::WorkflowContextGenerationService) do |service|
      allow(service).to receive(:generate_oauth_token_with_composite_identity_support)
        .with(expires_in: ::Ai::DuoWorkflows::WorkloadCredential::EXPIRES_IN)
        .and_return(ServiceResponse.success(payload: oauth_token))
      allow(service).to receive(:generate_workflow_token)
        .and_return(ServiceResponse.success(payload: workflow_service_token))
    end
  end

  shared_examples "returns error response" do |expected_message|
    it "returns an error service response" do
      response = service.execute

      expect(response).to be_error
      expect(response.message).to match_array(expected_message)
    end
  end

  shared_examples 'starts workflow execution' do
    it_behaves_like 'creates CI pipeline for Duo Workflow execution' do
      subject { service.execute }
    end

    it 'returns a success response' do
      response = service.execute

      expect(response).to be_success
      expect(response[:workflow]).to eq(Ai::DuoWorkflows::Workflow.last)
      expect(response[:workload_id]).to eq(Ci::Workloads::Workload.last.id)
      expect(response[:flow_config]).to eq(json_config.to_yaml)
    end
  end

  it 'runs the created session through the shared entry point' do
    allow(user).to receive(:allowed_to_use?).and_return(true)

    expect(::Ai::DuoWorkflows::ExecuteRunService).to receive(:new).with(
      an_instance_of(::Ai::DuoWorkflows::Workflow),
      event: { type: :input, text: goal },
      runtime: nil,
      context: { additional_context: nil, event_type: nil, triggering_conversation: nil },
      source_branch: nil,
      provision_membership: false
    ).and_call_original

    expect(service.execute).to be_success
  end

  it 'binds the workflow token to the foundational flow the caller named, as recorded on the session' do
    allow(user).to receive(:allowed_to_use?).and_return(true)
    allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
    params.merge!(
      json_config: nil, flow_definition: 'developer/v1',
      flow_config_id: 'developer', flow_version: '^3.0.0', flow_config_schema_version: 'v1'
    )

    expect_next_instance_of(::Ai::DuoWorkflows::WorkflowContextGenerationService) do |context_service|
      allow(context_service).to receive_messages(
        generate_oauth_token_with_composite_identity_support: ServiceResponse.success(payload: oauth_token),
        duo_agent_platform_feature_setting: nil
      )
      expect(context_service).to receive(:generate_workflow_token)
        .with(hash_including(flow_config_id: 'developer', flow_version: '^3.0.0', flow_config_schema_version: 'v1'))
        .and_return(ServiceResponse.success(payload: workflow_service_token))
    end

    response = service.execute

    expect(response).to be_success
    expect(response[:workflow].foundational_flow_params)
      .to include(flow_config_id: 'developer', flow_version: '^3.0.0', flow_config_schema_version: 'v1')
  end

  it 'propagates the reason from a failed workflow creation so callers can classify it' do
    allow(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new).and_return(
      instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
        execute: ServiceResponse.error(message: 'Usage quota exceeded', payload: { reason: :usage_quota_exceeded }))
    )

    response = service.execute

    expect(response).to be_error
    expect(response.reason).to eq(:usage_quota_exceeded)
  end

  context 'when json_config is missing' do
    let(:json_config) { nil }

    context 'when flow_definition is provided' do
      let(:params) do
        {
          json_config: json_config,
          container: container,
          goal: goal,
          flow_definition: 'fix_pipeline/v1',
          service_account: service_account
        }
      end

      before do
        allow(user).to receive(:allowed_to_use?).and_return(true)
        allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
      end

      it_behaves_like 'starts workflow execution'
    end

    context 'when the foundational flow resolves no flow_config_id' do
      let(:params) do
        { json_config: nil, container: container, goal: goal, flow_definition: 'retired_flow/v1',
          service_account: service_account }
      end

      before do
        allow(user).to receive(:allowed_to_use?).and_return(true)
        # A catalog item still points at a foundational flow that is no longer registered.
        item.update_column(:foundational_flow_reference, 'retired_flow/v1')
      end

      it 'refuses the run before creating a session or minting any token' do
        expect(::Ai::DuoWorkflows::CreateWorkflowService).not_to receive(:new)
        expect(::Ai::DuoWorkflows::WorkflowContextGenerationService).not_to receive(:new)

        response = service.execute

        expect(response).to be_error
        expect(response.reason).to eq(:unbound_flow_config)
        expect(response.message).to contain_exactly(::Ai::DuoWorkflows::FoundationalFlowBinding::UNBOUND_ERROR)
      end

      context 'when the caller passes a flow_config_id explicitly' do
        before do
          params.merge!(flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0')
        end

        it 'does not refuse in validation' do
          expect(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).not_to receive(:call)

          expect(service.execute.reason).not_to eq(:unbound_flow_config)
        end
      end

      context 'when resuming a session of that flow' do
        let(:existing_workflow) do
          create(:duo_workflows_workflow, :input_required, project: project, user: user, goal: 'existing goal',
            service_account: service_account, workflow_definition: 'retired_flow/v1')
        end

        before do
          params.merge!(resume_context: { existing_workflow: existing_workflow, human_approval: true })
        end

        it 'leaves the refusal to the runtime, which reads the session' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).not_to receive(:new)
          expect(::Ai::DuoWorkflows::WorkflowContextGenerationService).not_to receive(:new)

          response = service.execute

          expect(response.reason).to eq(:unbound_flow_config)
          # Only the runtime's refusal returns the session; validation's returns none.
          expect(response.payload[:workflow]).to eq(existing_workflow)
        end
      end
    end

    context 'when flow_definition is not provided' do
      it_behaves_like 'returns error response', 'JSON config is required'
    end
  end

  context 'when current_user is missing' do
    let(:user) { nil }

    it_behaves_like 'returns error response', 'You have insufficient permissions'
  end

  context 'when container is missing' do
    let(:container) { nil }

    it_behaves_like 'returns error response', 'You have insufficient permissions'
  end

  context 'when goal is missing' do
    let(:goal) { nil }

    it_behaves_like 'returns error response', 'Goal is required'

    context 'when goal is empty string' do
      let(:goal) { '' }

      it_behaves_like 'returns error response', 'Goal is required'
    end
  end

  context 'with a container where the user is not a developer' do
    let(:user) { create(:user, reporter_of: project) }

    it_behaves_like 'returns error response', 'You have insufficient permissions'

    context 'when the container does not own the catalog item' do
      let(:project) { item_enabled_project }
      let(:user) { create(:user, reporter_of: item_enabled_project) }

      it_behaves_like 'returns error response', 'You have insufficient permissions'
    end
  end

  context 'when source_branch and additional_context are provided' do
    let(:params) { super().merge(source_branch: 'test-branch', additional_context: [{ key: 'val' }]) }
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
    end

    it_behaves_like 'starts workflow execution'

    it 'passes source_branch and additional_context to StartWorkflowService' do
      expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
        params = args[:params]

        expect(params[:source_branch]).to eq('test-branch')
        expect(params[:additional_context]).to eq([{ key: 'val' }])

        start_workflow_service
      end

      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))

      service.execute
    end

    it 'passes the root namespace to metadata for extended logging check' do
      expect(::Gitlab::DuoWorkflow::Client).to receive(:metadata)
        .with(user, namespace: project.root_ancestor, project: project)
        .and_call_original

      allow(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new)
        .and_return(instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: created_workflow })))
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)

      service.execute
    end

    context 'when container is a group' do
      let(:container) { group }

      before do
        allow(Ability).to receive(:allowed?)
          .with(user, :execute_ai_catalog_item, group).and_return(true)
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(group, :duo_workflow).and_return(true)
      end

      it 'returns the CI runtime error, since CI runs need a project' do
        namespace_workflow = create(:duo_workflows_workflow, :created, namespace: group, user: user,
          service_account: service_account)
        allow(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new)
          .and_return(instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
            execute: ServiceResponse.success(payload: { workflow: namespace_workflow })))
        expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

        response = service.execute

        expect(response).to be_error
        expect(response.message).to contain_exactly('Only project-level workflow is supported')
      end
    end
  end

  context 'with trigger metadata' do
    let(:params) do
      super().merge(
        trigger_source: :scheduled,
        trigger_flow_trigger_id: 123,
        trigger_flow_schedule_id: 456,
        trigger_event_type: :scheduled
      )
    end

    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
    end

    it 'passes trigger metadata to CreateWorkflowService, since trigger_source is attr_readonly' do
      expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
        expect(args[:params]).to include(
          trigger_source: :scheduled,
          trigger_flow_trigger_id: 123,
          trigger_flow_schedule_id: 456,
          trigger_event_type: :scheduled
        )

        instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: created_workflow }))
      end

      service.execute
    end

    it 'passes trigger_event_type through workflow params' do
      expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
        expect(args[:params]).to include(trigger_event_type: :scheduled)
        expect(args).not_to have_key(:trigger_event_type)

        instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: created_workflow }))
      end

      service.execute
    end

    it 'writes trigger_event_type on the created workflow' do
      response = service.execute

      expect(response).to be_success
      expect(response[:workflow].trigger_event_type).to eq('scheduled')
      expect(response[:workflow].trigger_flow_trigger_id).to eq(123)
    end

    it 'passes trigger_source to WorkflowContextGenerationService' do
      expect(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new)
        .with(hash_including(trigger_source: 'scheduled'))
        .and_call_original

      service.execute
    end

    it 'binds the GitLab API token to the created workflow' do
      context_service_args = nil
      context_service_class = ::Ai::DuoWorkflows::WorkflowContextGenerationService
      allow(context_service_class).to receive(:new).and_wrap_original do |original, **args|
        context_service_args = args
        original.call(**args).tap do |context_service|
          allow(context_service).to receive_messages(
            generate_oauth_token_with_composite_identity_support: ServiceResponse.success(payload: oauth_token),
            generate_workflow_token: ServiceResponse.success(payload: workflow_service_token)
          )
        end
      end

      response = service.execute

      expect(context_service_args[:workflow_id]).to eq(response[:workflow].id)
    end
  end

  context 'with a parent workflow' do
    let(:parent_workflow) { build_stubbed(:duo_workflows_workflow) }
    let(:params) { super().merge(parent_workflow: parent_workflow) }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
    end

    it 'passes the parent workflow to CreateWorkflowService' do
      expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
        expect(args[:params]).to include(parent_workflow: parent_workflow)

        instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.error(message: 'stop', payload: {}))
      end

      service.execute
    end
  end

  context 'with skip_title_generation' do
    let(:params) { super().merge(skip_title_generation: true) }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
    end

    it 'passes skip_title_generation to CreateWorkflowService' do
      expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
        expect(args[:params]).to include(skip_title_generation: true)

        instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.error(message: 'stop', payload: {}))
      end

      service.execute
    end
  end

  context 'when no trigger metadata is provided' do
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
    end

    it 'omits trigger keys entirely rather than passing them as nil' do
      expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
        expect(args[:params]).not_to have_key(:trigger_source)
        expect(args[:params]).not_to have_key(:trigger_flow_trigger_id)
        expect(args[:params]).not_to have_key(:trigger_flow_schedule_id)
        expect(args[:params]).not_to have_key(:trigger_event_type)
        expect(args[:params]).not_to have_key(:parent_workflow)
        expect(args[:params]).not_to have_key(:skip_title_generation)

        instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: created_workflow }))
      end

      service.execute
    end
  end

  context 'when source_type is provided' do
    let(:params) { super().merge(source_type: :flow_trigger) }
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
    end

    it 'writes source_type on the created workflow' do
      response = service.execute

      expect(response).to be_success
      expect(response[:workflow].source_type).to eq('flow_trigger')
    end
  end

  context 'when current_user is the service account (autonomous execution)' do
    let(:user) { service_account }
    let(:params) { super().merge(event_type: :scheduled) }
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }

    before do
      allow(service_account).to receive(:allowed_to_use?).and_return(true)
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
    end

    it 'authorizes and creates the workflow as the service account' do
      expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new)
        .with(container: container, current_user: service_account, params: anything)
        .and_return(
          instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
            execute: ServiceResponse.success(payload: { workflow: created_workflow }))
        )

      expect(service.execute).to be_success
    end
  end

  context 'when validation passes' do
    let(:create_workflow_service) { instance_double(::Ai::DuoWorkflows::CreateWorkflowService) }
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }
    let(:oauth_service) { instance_double(::Ai::DuoWorkflows::CreateOauthAccessTokenService) }
    let(:workflow_client) { instance_double(::Ai::DuoWorkflow::DuoWorkflowService::Client) }
    # A refusal before the session exists returns none; a failed start returns the created session.
    let(:expected_workflow) { be_nil }

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
    end

    shared_examples 'skips workflow execution' do
      it_behaves_like 'prevents CI pipeline creation for Duo Workflow' do
        subject { service.execute }
      end

      it 'returns an error response' do
        response = service.execute

        expect(response).to be_error
        expect(response[:workflow]).to expected_workflow
        expect(response[:workload_id]).to be_nil
      end
    end

    context 'when workflow creation fails' do
      before do
        allow(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new).and_return(create_workflow_service)
        allow(create_workflow_service).to receive(:execute)
          .and_return(ServiceResponse.error(message: 'Workflow creation failed'))
      end

      it_behaves_like 'returns error response', 'Workflow creation failed'
    end

    context 'when workflow creation fails with an http_status and reason' do
      before do
        allow(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new).and_return(create_workflow_service)
        allow(create_workflow_service).to receive(:execute)
          .and_return(ServiceResponse.error(
            message: 'No eligible runner',
            http_status: :unprocessable_entity, # rubocop:disable Gitlab/ServiceResponse -- Preserve the actual behavior of the service response.
            payload: { reason: :no_eligible_runner }
          ))
      end

      it 'forwards the http_status and reason so callers can map the status' do
        response = service.execute

        expect(response).to be_error
        expect(response.http_status).to eq(:unprocessable_entity)
        expect(response.reason).to eq(:no_eligible_runner)
        expect(response.payload[:reason]).to eq(:no_eligible_runner)
      end
    end

    context 'when workflow creation succeeds' do
      it_behaves_like 'starts workflow execution'

      context 'when item_version is provided' do
        let(:item_version) { create(:ai_catalog_flow_version) }
        let(:params) { super().merge(item_version: item_version) }

        it 'includes ai_catalog_item_version_id in CreateWorkflowService params' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
            expect(args[:params][:ai_catalog_item_version_id]).to eq(item_version.id)
          end.and_call_original

          service.execute
        end
      end

      context 'when title is provided' do
        let(:params) { super().merge(title: 'My Custom Flow') }

        it 'sets the workflow title to the provided value' do
          expect do
            service.execute
          end.to change { Ai::DuoWorkflows::Workflow.count }.by(1)

          workflow = Ai::DuoWorkflows::Workflow.order(:id).last
          expect(workflow.title).to eq('My Custom Flow')
        end

        context 'when title exceeds max length' do
          let(:long_title) { 'a' * (Ai::DuoWorkflows::Workflow::TITLE_MAX_LENGTH + 10) }
          let(:params) { super().merge(title: long_title) }

          it 'truncates the title to TITLE_MAX_LENGTH' do
            expect do
              service.execute
            end.to change { Ai::DuoWorkflows::Workflow.count }.by(1)

            workflow = Ai::DuoWorkflows::Workflow.order(:id).last
            expect(workflow.title.length).to eq(Ai::DuoWorkflows::Workflow::TITLE_MAX_LENGTH)
          end
        end
      end

      it 'creates a Ai::DuoWorkflows::Workflow correctly' do
        expect do
          service.execute
        end.to change { Ai::DuoWorkflows::Workflow.count }.by(1)

        workflow_session = Ai::DuoWorkflows::Workflow.last

        expect(workflow_session).to have_attributes(
          goal: goal,
          environment: 'web',
          workflow_definition: 'ai_catalog_agent',
          agent_privileges: described_class::AGENT_PRIVILEGES,
          pre_approved_agent_privileges: described_class::AGENT_PRIVILEGES,
          allow_agent_to_request_user: false
        )
      end

      context 'when the flow is a foundational flow' do
        let(:params) { super().merge(flow_definition: 'developer/v1') }

        before do
          allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
        end

        it 'grants the privileges the flow definition declares, not the constant' do
          service.execute

          declared = ::Ai::Catalog::FoundationalFlow.developer_v1.agent_privileges
          workflow_session = Ai::DuoWorkflows::Workflow.last

          expect(workflow_session.workflow_definition).to eq('developer/v1')
          expect(workflow_session.agent_privileges).to eq(declared)
          expect(workflow_session.pre_approved_agent_privileges).to eq(declared)
          expect(declared).not_to eq(described_class::AGENT_PRIVILEGES)
        end

        it 'uses the environment the flow definition declares, not the constant' do
          flow = ::Ai::Catalog::FoundationalFlow.developer_v1
          allow(flow).to receive(:environment).and_return('ambient')
          allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).and_call_original
          allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).with('developer/v1').and_return(flow)

          # A catalog run sets no source_type, so it never selects the Slack surface.
          expect(::Ai::ToolRules::GovernanceSurface).to receive(:from_environment)
            .with('ambient', container: project, workflow_definition: 'developer/v1', source_type: nil)
            .twice.and_call_original

          service.execute

          expect(Ai::DuoWorkflows::Workflow.last.environment).to eq('ambient')
        end

        it 'does not let the agent request a user' do
          service.execute

          expect(Ai::DuoWorkflows::Workflow.last.allow_agent_to_request_user).to be(false)
        end

        context 'when the flow definition declares that the agent may request a user' do
          let(:flow) { ::Ai::Catalog::FoundationalFlow.developer_v1 }

          before do
            allow(flow).to receive(:allow_agent_to_request_user).and_return(true)
            allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).and_call_original
            allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).with('developer/v1').and_return(flow)
          end

          it 'still does not let the agent request a user' do
            service.execute

            expect(Ai::DuoWorkflows::Workflow.last.allow_agent_to_request_user).to be(false),
              'Catalog flow runs have no user attached, so the flow definition must not re-open the prompt'
          end
        end

        context 'when the flow definition narrows its pre-approved privileges' do
          let(:flow) { ::Ai::Catalog::FoundationalFlow.developer_v1 }

          before do
            allow(flow).to receive(:pre_approved_agent_privileges)
              .and_return([::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB])
            allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).and_call_original
            allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).with('developer/v1').and_return(flow)
          end

          it 'pre-approves only the narrowed set' do
            service.execute

            workflow_session = Ai::DuoWorkflows::Workflow.last

            expect(workflow_session.agent_privileges).to eq(flow.agent_privileges)
            expect(workflow_session.pre_approved_agent_privileges)
              .to eq([::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB])
          end
        end
      end

      context 'when the foundational flow has no coding environment' do
        let(:additional_context) { [{ 'Category' => 'pipeline', 'Content' => 'job 42 failed', 'Metadata' => {} }] }
        let(:params) do
          super().merge(
            flow_definition: 'recommend_reviewers/v1', event_type: 'merge_request',
            additional_context: additional_context
          )
        end

        let(:flow) { ::Ai::Catalog::FoundationalFlow.recommend_reviewers_v1 }

        before do
          allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
          allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).and_call_original
          allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference)
            .with('recommend_reviewers/v1').and_return(flow)
        end

        it 'queues the turn on Workhorse with its trigger context instead of starting a CI job' do
          expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)
          allow(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

          response = service.execute

          expect(response).to be_success
          expect(response[:workload_id]).to be_nil
          expect(::Ai::Messaging::ServerSideTurnWorker).to have_received(:perform_async).with(
            response[:workflow].id, nil, nil,
            { 'event_type' => 'merge_request', 'additional_context' => additional_context }
          )
        end

        context 'when the caller asks for a CI run' do
          let(:params) { super().merge(runtime: :ci) }

          it 'starts a CI job' do
            expect(service.execute[:workload_id]).to eq(Ci::Workloads::Workload.last.id)
          end
        end

        context 'when the caller asks for a Workhorse run of a flow that needs a full environment' do
          let(:params) { super().merge(runtime: :workhorse) }

          before do
            allow(flow).to receive(:coding_environment).and_return('full')
          end

          it 'rejects the run instead of starting a CI job' do
            expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

            expect(service.execute.reason).to eq(:unsupported_environment)
          end
        end

        context 'when the caller asks for a runtime that does not resolve' do
          let(:params) { super().merge(runtime: 'workhorse ') }

          before do
            project.project_setting.update!(duo_remote_flows_enabled: false)
          end

          it 'rejects the run instead of falling back to the flow default', :aggregate_failures do
            expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)
            expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

            expect(service.execute.reason).to eq(:runtime_unknown)
          end
        end

        context 'when resuming a session that ran on Workhorse' do
          let(:existing_workflow) do
            create(:duo_workflows_workflow, :tool_call_approval_required, project: project, user: user,
              workflow_definition: 'recommend_reviewers/v1')
          end

          let(:params) do
            super().merge(resume_context: { existing_workflow: existing_workflow, human_approval: true })
          end

          it 'continues it on Workhorse instead of starting a CI job', :aggregate_failures do
            expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to receive(:new)
            allow(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

            expect(service.execute).to be_success
            expect(::Ai::Messaging::ServerSideTurnWorker).to have_received(:perform_async)
              .with(existing_workflow.id, { 'approval' => {} }, nil, anything)
          end
        end

        context 'when answering a question of a session that ran on Workhorse' do
          let(:existing_workflow) do
            create(:duo_workflows_workflow, :input_required, project: project, user: user,
              service_account: service_account, workflow_definition: 'recommend_reviewers/v1')
          end

          let(:params) do
            super().merge(
              resume_context: { existing_workflow: existing_workflow, human_approval: false, human_message: 'Use Go' }
            )
          end

          it "sends the reply as the gate's decision on Workhorse instead of starting a CI job" do
            expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to receive(:new)
            allow(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

            expect(service.execute).to be_success
            expect(::Ai::Messaging::ServerSideTurnWorker).to have_received(:perform_async)
              .with(existing_workflow.id, { 'rejection' => { 'message' => 'Use Go' } }, nil, anything)
          end

          context 'when the project does not allow flow execution' do
            before do
              project.project_setting.update!(duo_remote_flows_enabled: false)
            end

            it 'refuses the resume without queueing the turn', :aggregate_failures do
              expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

              response = service.execute

              expect(response).to be_error
              expect(response.reason).to eq(:feature_unavailable)
            end
          end
        end

        context 'when the turn cannot be queued' do
          before do
            allow_next_instance_of(::Ai::DuoWorkflows::ExecuteRunService) do |run_service|
              allow(run_service).to receive(:execute)
                .and_return(ServiceResponse.error(message: 'unsupported', reason: :unsupported_environment))
            end
          end

          it 'returns the error' do
            expect(service.execute.reason).to eq(:unsupported_environment)
          end
        end

        context 'when the project does not allow flow execution' do
          before do
            project.project_setting.update!(duo_remote_flows_enabled: false)
          end

          it 'returns an error without queueing the turn', :aggregate_failures do
            expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

            response = service.execute

            expect(response).to be_error
            expect(response.reason).to eq(:feature_unavailable)
          end
        end
      end

      context 'with a custom flow item version' do
        let!(:item_version) do
          create(:ai_catalog_flow_version, :released, item: create(:ai_catalog_flow, project: project))
        end

        let(:json_config) { item_version.definition.except('yaml_definition') }
        let(:params) { super().merge(item_version: item_version) }

        it 'passes all necessary parameters to StartWorkflowService' do
          workflow = nil
          expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
            workflow = args[:workflow]
            params = args[:params]

            expect(params[:goal]).to eq(goal)
            expect(params[:flow_config]).to eq(json_config)
            expect(params[:flow_config_schema_version]).to eq('v1')
            expect(params[:workflow_id]).to eq(workflow.id)
            expect(params[:workflow_oauth_token]).to be_present
            expect(params[:workflow_service_token]).to be_present
            expect(params[:duo_agent_platform_feature_setting]).to be_present

            start_workflow_service
          end
          allow(start_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workload_id: 123 }))

          service.execute
        end
      end

      context 'when the container does not own the catalog item' do
        let(:project) { item_enabled_project }
        let(:user) { create(:user, developer_of: item_enabled_project) }

        it_behaves_like 'starts workflow execution'
      end

      context 'when service_account is passed' do
        let(:service_account) { create(:user, :service_account, developer_of: project) }

        let(:params) { super().merge(service_account: service_account) }

        it 'creates the workflow with the service_account' do
          allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
          allow(start_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workload_id: 123 }))

          response = service.execute

          expect(response).to be_success

          workflow = response.payload[:workflow]
          expect(workflow.user).to eq(user)
          expect(workflow.service_account).to eq(service_account)
          expect(workflow.service_account_id).to eq(service_account.id)
        end

        it 'passes the service_account to the StartWorkflowService' do
          expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
            params = args[:params]

            expect(params[:service_account]).to eq(service_account)

            start_workflow_service
          end

          allow(start_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workload_id: 123 }))

          service.execute
        end

        it 'passes the service_account to CreateWorkflowService' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
            expect(args[:params][:service_account]).to eq(service_account)

            create_workflow_service
          end

          allow(create_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workflow: build(:duo_workflows_workflow) }))

          service.execute
        end
      end

      context 'when issue_id is passed' do
        let_it_be_with_reload(:issue) { create(:issue, project: project) }
        let(:params) { super().merge(issue_id: issue.iid) }

        it 'passes the issue_id to CreateWorkflowService' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
            expect(args[:params][:issue_id]).to eq(issue.iid)

            create_workflow_service
          end

          allow(create_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workflow: build(:duo_workflows_workflow) }))

          service.execute
        end

        context 'when issue_id is nil' do
          let(:params) { super().merge(issue_id: nil) }

          it 'does not pass issue_id to CreateWorkflowService' do
            expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
              expect(args[:params][:issue_id]).to be_nil

              create_workflow_service
            end

            allow(create_workflow_service).to receive(:execute)
              .and_return(ServiceResponse.success(payload: { workflow: build(:duo_workflows_workflow) }))

            service.execute
          end
        end
      end

      context 'when merge_request_id is passed' do
        let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project) }
        let(:params) { super().merge(merge_request_id: merge_request.iid) }

        it 'passes the merge_request_iid to CreateWorkflowService' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
            expect(args[:params][:merge_request_iid]).to eq(merge_request.iid)

            create_workflow_service
          end

          allow(create_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workflow: build(:duo_workflows_workflow) }))

          service.execute
        end
      end

      context 'when messaging_callback_context is passed' do
        let(:callback_context) { { 'adapter' => 'slack', 'channel_id' => 'C123' } }
        let(:params) { super().merge(messaging_callback_context: callback_context) }

        it 'passes messaging_callback_context to CreateWorkflowService' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
            expect(args[:params][:messaging_callback_context]).to eq(callback_context)

            create_workflow_service
          end

          allow(create_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workflow: build(:duo_workflows_workflow) }))

          service.execute
        end
      end

      context 'when messaging_callback_context is not passed' do
        it 'does not include messaging_callback_context in CreateWorkflowService params' do
          expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new) do |args|
            expect(args[:params]).not_to have_key(:messaging_callback_context)

            create_workflow_service
          end

          allow(create_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.success(payload: { workflow: build(:duo_workflows_workflow) }))

          service.execute
        end
      end

      context 'when oauth token creation fails' do
        before do
          allow_next_instance_of(::Ai::DuoWorkflows::WorkflowContextGenerationService) do |service|
            allow(service).to receive(:generate_oauth_token_with_composite_identity_support)
              .and_return(ServiceResponse.error(message: 'OAuth token creation failed'))
          end
        end

        it_behaves_like 'returns error response', 'Could not obtain authentication token'
      end

      context 'when workflow token creation fails' do
        before do
          allow_next_instance_of(::Ai::DuoWorkflows::WorkflowContextGenerationService) do |service|
            allow(service).to receive_messages(
              generate_oauth_token_with_composite_identity_support:
                ServiceResponse.success(payload: oauth_token),
              generate_workflow_token:
                ServiceResponse.error(message: 'Workflow token creation failed')
            )
          end
        end

        it_behaves_like 'returns error response', 'Could not obtain Duo Workflow token'
      end

      context 'when workflow start fails' do
        before do
          allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
          allow(start_workflow_service).to receive(:execute)
            .and_return(ServiceResponse.error(message: 'Workflow start failed'))
        end

        it_behaves_like 'returns error response', 'Workflow start failed'

        context 'when the reason is :repository_empty' do
          before do
            allow(start_workflow_service).to receive(:execute)
              .and_return(ServiceResponse.error(message: 'Workflow start failed', reason: :repository_empty))
          end

          it 'forwards the reason and maps it to an unprocessable_entity http_status' do
            response = service.execute

            expect(response).to be_error
            expect(response.reason).to eq(:repository_empty)
            expect(response.http_status).to eq(:unprocessable_entity)
          end
        end

        context 'when the reason is something else' do
          before do
            allow(start_workflow_service).to receive(:execute)
              .and_return(ServiceResponse.error(message: 'Workflow start failed', reason: :workload_failure))
          end

          it 'forwards the reason but leaves http_status nil' do
            response = service.execute

            expect(response).to be_error
            expect(response.reason).to eq(:workload_failure)
            expect(response.http_status).to be_nil
          end
        end
      end

      # Messaging adapters map the reason to a surface-specific error message.
      context 'when the caller provisions membership and the CI runtime cannot add the service account' do
        let(:params) { super().merge(provision_membership: true, service_account: create(:user, :service_account)) }

        before do
          allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_return(
            instance_double(::Ai::ServiceAccountMemberAddService,
              execute: ServiceResponse.error(message: 'Failed to add SA'))
          )
        end

        it 'returns the runtime reason and the created workflow', :aggregate_failures do
          expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

          response = service.execute

          expect(response).to be_error
          expect(response.reason).to eq(:service_account_error)
          expect(response.payload[:workflow]).to be_a(::Ai::DuoWorkflows::Workflow).and be_persisted
        end
      end

      context 'when duo_remote_flows_enabled settings is turned off' do
        let(:expected_workflow) { be_a(::Ai::DuoWorkflows::Workflow).and(have_attributes(created?: true)) }

        before do
          project.project_setting.update!(duo_remote_flows_enabled: false)
        end

        it_behaves_like 'skips workflow execution'
      end

      context 'when ci pipeline could not be created' do
        let(:pipeline) do
          instance_double(Ci::Pipeline, created_successfully?: false, full_error_messages: 'some errors')
        end

        let(:service_response) { ServiceResponse.error(message: 'Error in creating pipeline', payload: pipeline) }

        before do
          allow_next_instance_of(::Ci::CreatePipelineService) do |instance|
            allow(instance).to receive(:execute).and_return(service_response)
          end
        end

        it_behaves_like 'returns error response', 'Error in creating workload: some errors'
      end

      context 'when ai_catalog_restricted_to_group_hierarchy is enabled on the top-level group' do
        let!(:item) { create(:ai_catalog_flow, :public, project: item_project) }
        let!(:item_version) { create(:ai_catalog_flow_version, :released, item: item) }

        let(:params) { super().merge(item_version: item_version) }

        before_all do
          group.ai_settings.update!(ai_catalog_restricted_to_group_hierarchy: true)
        end

        context 'when item belongs to a project within the same top-level group' do
          let_it_be_with_reload(:item_project) { create(:project, group: group, developers: user) }

          it_behaves_like 'starts workflow execution'
        end

        context 'when item belongs to project outside the top-level group' do
          let_it_be_with_reload(:item_project) { create(:project, developers: user) }

          it_behaves_like 'skips workflow execution'
          it_behaves_like 'returns error response', 'You have insufficient permissions'

          context 'when item is foundational' do
            before do
              allow(item).to receive(:foundational?).and_return(true)
            end

            it_behaves_like 'starts workflow execution'
          end
        end
      end

      context 'when item is restricted' do
        let!(:item) { create(:ai_catalog_flow, :restricted, project: item_project) }
        let!(:item_version) { create(:ai_catalog_flow_version, :released, item: item) }

        let(:params) { super().merge(item_version: item_version) }

        before do
          group.ai_settings.update!(ai_catalog_restricted_to_group_hierarchy: false)
        end

        context 'when item belongs to a project within the same top-level group' do
          let_it_be(:item_project, freeze: false) { create(:project, group: group, developers: user) }

          it_behaves_like 'starts workflow execution'
        end

        context 'when item belongs to project outside the top-level group' do
          let_it_be(:item_project, freeze: false) { create(:project, developers: user) }

          it_behaves_like 'skips workflow execution'
          it_behaves_like 'returns error response', 'You have insufficient permissions'
        end
      end
    end

    context 'when workflow_attributes is provided' do
      let(:params) do
        super().merge(workflow_attributes: { agent_privileges: [1], image: 'ruby:3.3', trigger_event_type: 'mention' })
      end

      it 'lets them override the default workflow attributes' do
        expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new).with(
          container: project,
          current_user: user,
          params: hash_including(
            agent_privileges: [1],
            pre_approved_agent_privileges: described_class::AGENT_PRIVILEGES,
            image: 'ruby:3.3',
            trigger_event_type: 'mention'
          )
        ).and_return(instance_double(::Ai::DuoWorkflows::CreateWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: created_workflow })))
        allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)
        allow(start_workflow_service).to receive(:execute)
          .and_return(ServiceResponse.success(payload: { workload_id: 123 }))

        expect(service.execute).to be_success
      end
    end

    context 'when the caller passes a resource' do
      let(:pipeline) { build_stubbed(:ci_pipeline, project: project) }
      let(:params) { super().merge(resource: pipeline) }

      it 'hands it to CreateWorkflowService for the on_session_created hook' do
        expect(::Ai::DuoWorkflows::CreateWorkflowService).to receive(:new).with(
          container: project,
          current_user: user,
          params: hash_including(resource: pipeline)
        ).and_call_original

        service.execute
      end
    end

    context 'when resume_context is provided' do
      let(:status) { :tool_call_approval_required }
      let(:existing_workflow) do
        create(:duo_workflows_workflow, status, project: project, user: user, goal: 'existing goal',
          service_account: service_account)
      end

      let(:params) do
        {
          json_config: json_config,
          container: project,
          resume_context: {
            existing_workflow: existing_workflow,
            human_approval: false,
            human_message: 'not this way'
          }
        }
      end

      before do
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(start_workflow_service)
        allow(start_workflow_service).to receive(:execute)
                                           .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
      end

      it 'does not call CreateWorkflowService' do
        expect(::Ai::DuoWorkflows::CreateWorkflowService).not_to receive(:new)
        service.execute
      end

      it 'does not add the service account to the project' do
        expect(::Ai::ServiceAccountMemberAddService).not_to receive(:new)

        expect(service.execute).to be_success
      end

      where(:status) { %i[tool_call_approval_required plan_approval_required input_required] }

      with_them do
        it 'resumes the existing workflow with the decision as an approval event' do
          expect(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new) do |args|
            expect(args[:workflow]).to eq(existing_workflow)

            params = args[:params]
            expect(params[:goal]).to eq('existing goal')
            expect(params[:human_approval]).to be false
            expect(params[:human_message]).to eq('not this way')

            start_workflow_service
          end

          expect(service.execute).to be_success
        end

        it 'refuses an approval that carries a message without resuming', :aggregate_failures do
          params[:resume_context].merge!(human_approval: true, human_message: 'approved')

          expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to receive(:new)

          response = service.execute

          expect(response.reason).to eq(:approval_with_message)
          expect(response.message).to eq([::Ai::DuoWorkflows::RunEvent::APPROVAL_WITH_MESSAGE_ERROR])
        end
      end
    end
  end

  context 'when caller provides resolved flow params' do
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }
    let(:params) do
      {
        json_config: json_config,
        container: container,
        goal: goal,
        service_account: service_account,
        flow_definition: 'developer/v1',
        flow_config_id: 'developer',
        flow_config_schema_version: 'v1',
        flow_version: '2.0.0'
      }
    end

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
    end

    # The @GitLabDuo mention assistant runs its own flow config under code_review/v1.
    it 'passes caller-provided flow params through to StartWorkflowService' do
      expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
        start_params = args[:params]

        expect(start_params[:flow_definition]).to eq('developer/v1')
        expect(start_params[:flow_config_id]).to eq('developer')
        expect(start_params[:flow_config_schema_version]).to eq('v1')
        expect(start_params[:flow_version]).to eq('2.0.0')

        start_workflow_service
      end

      service.execute
    end

    it 'records the caller-provided flow as the one the session started with' do
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_workflow_service)

      service.execute

      expect(::Gitlab::Json::SafeParser.parse(Ai::DuoWorkflows::Workflow.last.flow_metadata_json)).to eq(
        'flow_id' => 'developer', 'schema_version' => 'v1', 'flow_version' => '2.0.0',
        'flow_version_constraint' => '2.0.0'
      )
    end
  end

  context 'with trigger context params' do
    let(:start_workflow_service) { instance_double(::Ai::DuoWorkflows::StartWorkflowService) }
    let(:params) do
      {
        json_config: json_config,
        container: container,
        goal: goal,
        service_account: service_account,
        flow_definition: 'security_review/v1',
        event_type: 'mention',
        triggering_conversation: 'developer question'
      }
    end

    before do
      allow(user).to receive(:allowed_to_use?).and_return(true)
      allow(start_workflow_service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { workload_id: 123 }))
    end

    context 'when a foundational flow mention has a messaging callback binding' do
      let(:params) do
        super().merge(messaging_callback_context: { 'adapter' => 'gitlab_duo_note', 'note_id' => 1 })
      end

      before do
        allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
      end

      it 'passes the trigger context to StartWorkflowService' do
        expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
          expect(args[:params][:event_type]).to eq('mention')
          expect(args[:params][:triggering_conversation]).to eq('developer question')

          start_workflow_service
        end

        service.execute
      end
    end

    context 'when a foundational flow mention has no messaging callback binding' do
      before do
        allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
      end

      it 'withholds the trigger context so the flow takes its default route' do
        expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
          expect(args[:params]).not_to have_key(:event_type)
          expect(args[:params]).not_to have_key(:triggering_conversation)

          start_workflow_service
        end

        service.execute
      end
    end

    context 'when a non-foundational flow mention has no messaging callback binding' do
      it 'passes the trigger context to StartWorkflowService' do
        expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
          expect(args[:params][:event_type]).to eq('mention')
          expect(args[:params][:triggering_conversation]).to eq('developer question')

          start_workflow_service
        end

        service.execute
      end
    end

    context 'when a foundational flow is triggered by a non-mention event without a callback binding' do
      let(:params) { super().merge(event_type: 'assign_reviewer', triggering_conversation: nil) }

      before do
        allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
      end

      it 'passes the event type to StartWorkflowService' do
        expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
          expect(args[:params][:event_type]).to eq('assign_reviewer')

          start_workflow_service
        end

        service.execute
      end
    end

    context 'when a foundational flow has report_artifacts' do
      let(:flow) { ::Ai::Catalog::FoundationalFlow.developer_v1 }
      let(:params) { super().merge(flow_definition: 'developer/v1') }

      before do
        allow(::Ai::Catalog::Item).to receive(:with_foundational_flow_reference).and_return([item])
        allow(flow).to receive(:report_artifacts).and_return({ 'sast' => ['gl-sast-report.json'] })
        allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).and_call_original
        allow(::Ai::Catalog::FoundationalFlow).to receive(:find_by_reference).with('developer/v1').and_return(flow)
      end

      it 'forwards report_artifacts to StartWorkflowService' do
        expect(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |args|
          expect(args[:params][:report_artifacts]).to eq({ 'sast' => ['gl-sast-report.json'] })

          start_workflow_service
        end

        service.execute
      end
    end
  end
end
