# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ExecuteRunService, feature_category: :duo_agent_platform do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:service_account) { create(:user, :service_account) }
  # Not a project member, so a run that provisions has to add it.
  let_it_be(:new_account) { create(:user, :service_account) }

  let(:workflow_definition) { 'developer/v1' }
  let(:workflow) do
    create(:duo_workflows_workflow, :created, user: user, project: project, service_account: service_account,
      workflow_definition: workflow_definition)
  end

  let(:event) { { type: :input, text: 'Fix the pipeline' } }
  let(:runtime) { nil }
  let(:start_result) { ServiceResponse.success(payload: { workload_id: 123 }) }

  let(:provision_membership) { false }

  subject(:result) do
    described_class.new(workflow, event: event, runtime: runtime, provision_membership: provision_membership).execute
  end

  before_all do
    project.add_developer(service_account)
  end

  before do
    allow(Ability).to receive(:allowed?).and_call_original
    allow(Ability).to receive(:allowed?).with(user, :execute_duo_workflow_in_ci, anything).and_return(true)
    allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_return(
      instance_double(::Ai::ServiceAccountMemberAddService, execute: ServiceResponse.success)
    )
    context_service = instance_double(
      ::Ai::DuoWorkflows::WorkflowContextGenerationService,
      generate_workflow_token: ServiceResponse.success(payload: { token: 'workflow-token' }),
      duo_agent_platform_feature_setting: nil
    )
    allow(context_service).to receive(:generate_oauth_token_with_composite_identity_support)
      .with(expires_in: ::Ai::DuoWorkflows::WorkloadCredential::EXPIRES_IN)
      .and_return(ServiceResponse.success(payload: {
        oauth_access_token: instance_double(Doorkeeper::AccessToken, plaintext_token: 'oauth-token')
      }))
    allow(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new).and_return(context_service)
    allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return(
      { flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0' }
    )
    allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(
      instance_double(::Ai::DuoWorkflows::StartWorkflowService, execute: start_result)
    )
  end

  describe '.runtime_for' do
    subject(:resolved) { described_class.runtime_for(definition, override: override) }

    let(:definition) { 'slack_assistant/v1' }
    let(:override) { nil }

    context 'with a valid override' do
      let(:override) { 'ci' }

      it 'returns the override' do
        expect(resolved).to eq(:ci)
      end
    end

    context 'with an unknown override' do
      let(:override) { :bogus }

      it 'returns nil' do
        expect(resolved).to be_nil
      end
    end

    context 'without an override' do
      it 'infers Workhorse from a none coding environment' do
        expect(resolved).to eq(:workhorse)
      end

      context 'with a full coding environment' do
        let(:definition) { 'developer/v1' }

        it 'infers CI' do
          expect(resolved).to eq(:ci)
        end
      end
    end
  end

  describe '.run_refusal' do
    using RSpec::Parameterized::TableSyntax

    subject(:refusal) { described_class.run_refusal(Ai::DuoWorkflows::RunIdentity.new(workflow, runtime: runtime)) }

    where(:runtime, :flows_allowed, :message) do
      :ci        | true  | nil
      :workhorse | true  | nil
      :ci        | false | 'Can not execute workflow in CI'
      :workhorse | false | 'Can not execute workflow'
    end

    with_them do
      before do
        allow(Ability).to receive(:allowed?).with(user, :execute_duo_workflow_in_ci, workflow).and_return(flows_allowed)
      end

      it 'applies the project setting to a run that acts as the service account' do
        expect(refusal&.message).to eq(message)
      end
    end

    context 'when the run acts as the user' do
      let(:runtime) { :workhorse }
      let(:workflow) { create(:duo_workflows_workflow, user: user, project: project, service_account: nil) }

      it 'does not apply the project setting, as for Slack' do
        allow(Ability).to receive(:allowed?).with(user, :execute_duo_workflow_in_ci, workflow).and_return(false)

        expect(refusal).to be_nil
      end
    end

    context 'when the runtime cannot act as the identity' do
      let(:runtime) { :ci }
      let(:workflow) { create(:duo_workflows_workflow, user: user, project: project, service_account: nil) }

      it 'refuses the identity' do
        expect(refusal.reason).to eq(:unsupported_identity)
      end
    end

    # Ai::FlowTrigger#autonomous_account_not_composite keeps autonomous accounts non-composite, so this
    # pins what happens if one slips through: the run is refused, not run as somebody else.
    context 'when a scheduled run acts as a composite service account that nothing linked' do
      let(:runtime) { :workhorse }
      let(:composite_account) { create(:user, :service_account, composite_identity_enforced: true) }
      let(:workflow) do
        create(:duo_workflows_workflow, user: composite_account, project: project,
          service_account: composite_account, trigger_source: :scheduled)
      end

      before do
        allow(Ability).to receive(:policy_for).and_call_original
        allow(Ability).to receive(:policy_for).with(composite_account, workflow, any_args)
          .and_return(instance_double(::Ai::DuoWorkflows::WorkflowPolicy, allowed?: true))
      end

      it 'refuses because the composite identity check finds no linked user' do
        expect(refusal.reason).to eq(:feature_unavailable)
      end
    end
  end

  describe '.supports?' do
    using RSpec::Parameterized::TableSyntax

    where(:runtime, :definition, :supported) do
      :workhorse  | 'slack_assistant/v1' | true
      :workhorse  | 'developer/v1'       | false
      'ci'        | 'developer/v1'       | true
      :ci         | 'slack_assistant/v1' | true
      :client     | 'slack_assistant/v1' | false
    end

    with_them do
      it { expect(described_class.supports?(runtime, definition)).to eq(supported) }
    end
  end

  describe '.runtime_for_session' do
    using RSpec::Parameterized::TableSyntax

    subject(:resolved) { described_class.runtime_for_session(session, override: override) }

    where(:status, :definition, :override, :last_runtime, :expected) do
      :created        | 'developer/v1'       | 'ci'         | nil        | :ci
      :created        | 'developer/v1'       | 'workhorse ' | nil        | nil
      :created        | 'developer/v1'       | nil          | nil        | :ci
      :created        | 'slack_assistant/v1' | nil          | nil        | :workhorse
      :input_required | 'developer/v1'       | nil          | :workhorse | :workhorse
      :input_required | 'developer/v1'       | :workhorse   | :ci        | :workhorse
    end

    with_them do
      let(:session) { build_stubbed(:duo_workflows_workflow, status, workflow_definition: definition) }

      before do
        allow(session).to receive(:last_runtime).and_return(last_runtime)
      end

      it { expect(resolved).to eq(expected) }
    end
  end

  describe '#execute' do
    context 'with a first-turn event for a CI flow' do
      it 'infers CI and starts the workflow', :aggregate_failures do
        expect(result).to be_success
        expect(result.payload).to include(workflow: workflow, workload_id: 123)
        expect(::Ai::DuoWorkflows::StartWorkflowService).to have_received(:new)
      end

      it 'does not add the CI service account to the project' do
        result

        expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
      end

      context 'when the caller provisions membership' do
        let(:provision_membership) { true }
        let(:workflow) do
          create(:duo_workflows_workflow, :created, user: user, project: project, service_account: new_account,
            workflow_definition: workflow_definition)
        end

        before do
          allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_call_original
        end

        it 'adds the CI service account to the project, then starts the run', :aggregate_failures do
          expect(result).to be_success
          expect(::Ai::ServiceAccountMemberAddService).to have_received(:new).with(project, new_account)
          expect(project.member?(new_account)).to be(true)
          expect(::Ai::DuoWorkflows::StartWorkflowService).to have_received(:new)
        end
      end

      context 'when the foundational flow resolves no flow_config_id' do
        let(:provision_membership) { true }
        let(:workflow) do
          create(:duo_workflows_workflow, :created, user: user, project: project, service_account: new_account,
            workflow_definition: workflow_definition)
        end

        before do
          allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return({})
          allow(::Gitlab::Auth::Identity).to receive(:link_from_web_request)
        end

        it 'refuses before provisioning or linking the service account', :aggregate_failures do
          expect(result).to be_error
          expect(result.reason).to eq(:unbound_flow_config)
          expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
          expect(::Gitlab::Auth::Identity).not_to have_received(:link_from_web_request)
          expect(::Ai::DuoWorkflows::StartWorkflowService).not_to have_received(:new)
        end
      end

      it 'runs against the default branch when the session has no merge request' do
        result

        expect(::Ai::DuoWorkflows::StartWorkflowService).to have_received(:new).with(
          workflow: workflow,
          params: hash_including(source_branch: project.default_branch_or_main)
        )
      end

      context 'when the session is linked to a merge request' do
        let(:merge_request) { create(:merge_request, source_project: project, source_branch: 'feature-branch') }
        let(:workflow) do
          create(:duo_workflows_workflow, :created, user: user, project: project, service_account: service_account,
            workflow_definition: workflow_definition, merge_request: merge_request)
        end

        it 'runs against the merge request source branch' do
          result

          expect(::Ai::DuoWorkflows::StartWorkflowService).to have_received(:new).with(
            workflow: workflow,
            params: hash_including(source_branch: 'feature-branch')
          )
        end
      end
    end

    context 'with a first-turn event for a Workhorse flow' do
      let(:workflow_definition) { 'slack_assistant/v1' }

      it 'infers Workhorse and enqueues the turn worker' do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async).with(workflow.id, nil, nil, {})
        expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

        expect(result).to be_success
      end

      context 'with run context' do
        subject(:result) do
          described_class.new(
            workflow, event: event, runtime: runtime,
            context: { client_context: 'Slack context', event_type: 'mention', additional_context: nil }
          ).execute
        end

        it 'forwards it to the turn worker without nil keys' do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
            .with(workflow.id, nil, nil, { 'client_context' => 'Slack context', 'event_type' => 'mention' })

          expect(result).to be_success
        end

        context 'with Symbol keys and values' do
          subject(:result) do
            described_class.new(
              workflow, event: event, runtime: runtime,
              context: {
                additional_context: [{ Category: 'pipeline', Content: 'job 42 failed' }], event_type: :mention
              }
            ).execute
          end

          it 'converts keys and values to native JSON types', :aggregate_failures do
            expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async) do |*args|
              options = args.last

              expect([options]).to param_containing_valid_native_json_types
              expect(options).to eq(
                'additional_context' => [{ 'Category' => 'pipeline', 'Content' => 'job 42 failed' }],
                'event_type' => 'mention'
              )
            end

            expect(result).to be_success
          end
        end

        context 'with a nil context' do
          subject(:result) { described_class.new(workflow, event: event, runtime: runtime, context: nil).execute }

          it 'treats it as empty' do
            expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async).with(workflow.id, nil, nil, {})

            expect(result).to be_success
          end
        end
      end

      context 'with the request IP' do
        let(:ip_address) { '203.0.113.7' }
        let(:enqueued_job) { ::Ai::Messaging::ServerSideTurnWorker.jobs.last }

        around do |example|
          Sidekiq::Testing.fake! do
            ::Gitlab::IpAddressState.with(ip_address) { example.run }
          end
        end

        it 'enqueues the turn with it' do
          expect(result).to be_success
          expect(enqueued_job).to include('args' => [workflow.id, nil, nil, {}], 'ip_address_state' => ip_address)
        end

        context 'when the caller does not forward it' do
          subject(:result) do
            described_class.new(workflow, event: event, runtime: runtime, forward_client_ip: false).execute
          end

          it 'enqueues the turn without it' do
            expect(result).to be_success
            expect(enqueued_job).to include('args' => [workflow.id, nil, nil, {}], 'ip_address_state' => nil)
          end
        end
      end
    end

    context 'with a first-turn event for recommend_reviewers/v1 when the flag is enabled for the session user only' do
      let(:workflow_definition) { 'recommend_reviewers/v1' }

      before do
        stub_feature_flags(recommend_reviewers_on_workhorse: user)
      end

      it 'runs on Workhorse' do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async).with(workflow.id, nil, nil, {})

        expect(result).to be_success
      end
    end

    context 'with an approval event for a CI flow' do
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :approval, approved: true, message: nil } }

      it 'uses the derived CI runtime and resumes with the approval', :aggregate_failures do
        resume_service = instance_double(::Ai::DuoWorkflows::ResumeWorkflowService, execute: start_result)
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)

        expect(result).to be_success
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).to have_received(:new).with(
          workflow: workflow,
          params: hash_including(human_approval: true, human_message: nil)
        )
      end

      it 'accepts an approval event without a message' do
        resume_service = instance_double(::Ai::DuoWorkflows::ResumeWorkflowService, execute: start_result)
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)

        response = described_class.new(workflow, event: { type: :approval, approved: true }).execute

        expect(response).to be_success
      end
    end

    context 'with an approval event for a Workhorse flow' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :approval, approved: false, message: 'Do not proceed' } }

      it 'uses the derived Workhorse runtime and forwards the rejection' do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
          .with(workflow.id, { 'rejection' => { 'message' => 'Do not proceed' } }, nil, {})

        expect(result).to be_success
      end

      context 'when the previous run left its markers' do
        before do
          workflow.update!(messaging_callback_context: {
            'adapter' => 'slack', 'turn_started' => true, 'detached_turn' => true,
            'delivered_at' => '2026-11-20T10:00:00Z'
          })
        end

        it 'clears them before enqueueing the run, keeping the delivery claim' do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async) do
            expect(workflow.reload.messaging_callback_context).to include(
              'turn_started' => nil, 'detached_turn' => nil, 'delivered_at' => '2026-11-20T10:00:00Z'
            )
          end

          expect(result).to be_success
        end
      end

      it 'uses the previous CI workload runtime when present', :aggregate_failures do
        resume_service = instance_double(::Ai::DuoWorkflows::ResumeWorkflowService, execute: start_result)
        allow(workflow).to receive(:last_runtime).and_return(:ci)
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)

        expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)
        expect(result).to be_success
      end

      context 'with a plan approval event' do
        let(:workflow) do
          create(:duo_workflows_workflow, :plan_approval_required, user: user, project: project,
            service_account: service_account, workflow_definition: workflow_definition)
        end

        let(:event) { { type: :approval, approved: true } }

        it 'resumes through the same approval payload' do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
            .with(workflow.id, { 'approval' => {} }, nil, {})

          expect(result).to be_success
        end
      end

      context 'with an input event replying to input_required' do
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: user, project: project,
            service_account: service_account, workflow_definition: workflow_definition)
        end

        let(:event) { { type: :input, text: 'Please continue' } }

        it 'forwards the reply text to the worker' do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
            .with(workflow.id, nil, 'Please continue', {})

          expect(result).to be_success
        end
      end

      context 'with an approval event answering input_required' do
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: user, project: project,
            service_account: service_account, workflow_definition: workflow_definition)
        end

        let(:event) { { type: :approval, approved: false, message: 'Not this way' } }

        it "forwards the decision to the flow's gate, with no separate reply text" do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
            .with(workflow.id, { 'rejection' => { 'message' => 'Not this way' } }, nil, {})

          expect(result).to be_success
        end
      end
    end

    context 'with an approval event that carries a message' do
      using RSpec::Parameterized::TableSyntax

      let(:event) { { type: :approval, approved: true, message: 'Looks good' } }

      where(:status, :workflow_definition) do
        :input_required              | 'developer/v1'
        :tool_call_approval_required | 'developer/v1'
        :input_required              | 'slack_assistant/v1'
        :tool_call_approval_required | 'slack_assistant/v1'
      end

      with_them do
        let(:workflow) do
          create(:duo_workflows_workflow, status, user: user, project: project,
            service_account: service_account, workflow_definition: workflow_definition)
        end

        it 'refuses the run on either runtime before starting it', :aggregate_failures do
          expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to receive(:new)
          expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)
          expect(workflow).not_to receive(:reset_messaging_run!)

          expect(result).to be_error
          expect(result.reason).to eq(:approval_with_message)
          expect(result.message).to eq(::Ai::DuoWorkflows::RunEvent::APPROVAL_WITH_MESSAGE_ERROR)
        end
      end
    end

    context 'with an input event replying to input_required on CI' do
      let(:workflow) do
        create(:duo_workflows_workflow, :input_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :input, text: 'Please continue' } }

      it 'forwards the reply text as the fresh goal', :aggregate_failures do
        resume_service = instance_double(::Ai::DuoWorkflows::ResumeWorkflowService, execute: start_result)
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)

        expect(result).to be_success
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).to have_received(:new).with(
          workflow: workflow,
          params: hash_including(goal: 'Please continue')
        )
      end

      context 'when the resume fails' do
        let(:start_result) { ServiceResponse.error(message: 'no runner', reason: :workload_failed) }

        it 'returns the error' do
          allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(
            instance_double(::Ai::DuoWorkflows::ResumeWorkflowService, execute: start_result)
          )

          expect(result).to be_error
          expect(result.reason).to eq(:workload_failed)
        end
      end

      context 'when provisioning fails' do
        let(:provision_membership) { true }
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: user, project: project,
            service_account: new_account, workflow_definition: workflow_definition)
        end

        before do
          allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_return(
            instance_double(::Ai::ServiceAccountMemberAddService,
              execute: ServiceResponse.error(message: 'member add failed'))
          )
        end

        it 'returns the error' do
          expect(result).to be_error
          expect(result.reason).to eq(:service_account_error)
        end
      end
    end

    context 'with an input event for a session resting on CI', :clean_gitlab_redis_shared_state do
      let(:workflow) do
        create(:duo_workflows_workflow, :idle, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :input, text: 'Also update the changelog' } }
      let(:pipeline_status) { :success }
      let(:resume_service) { instance_double(::Ai::DuoWorkflows::ResumeWorkflowService, execute: start_result) }

      before do
        workload = create(:ci_workload, project: project,
          pipeline: create(:ci_pipeline, pipeline_status, project: project))
        workflow.workflows_workloads.create!(workload: workload, project: project)
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)
      end

      it 'starts the next turn with the message and frees the claim', :aggregate_failures do
        expect(result).to be_success
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).to have_received(:new)
          .with(workflow: workflow, params: hash_including(goal: 'Also update the changelog'))
        expect(::Ai::DuoWorkflows::TurnClaim.new(workflow.id).obtain).to be(true)
      end

      shared_examples 'a busy session' do |blocker|
        it 'starts no turn and logs which check held it back', :aggregate_failures do
          allow(::Gitlab::AppLogger).to receive(:info)

          expect(result).to be_error
          expect(result.reason).to eq(:turn_in_progress)
          expect(result.message).to eq(described_class::TURN_IN_PROGRESS_ERROR)
          expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to have_received(:new)
          expect(::Gitlab::AppLogger).to have_received(:info).with(hash_including(
            'message' => 'Duo session busy: next turn not started',
            ::Labkit::Fields::DUO_WORKFLOW_ID => workflow.id,
            'blocker' => blocker
          ))
        end
      end

      context 'when the previous CI job is still running' do
        let(:pipeline_status) { :running }

        it_behaves_like 'a busy session', :previous_job_running
      end

      context 'when another message holds the claim' do
        before do
          ::Ai::DuoWorkflows::TurnClaim.new(workflow.id).obtain
        end

        it_behaves_like 'a busy session', :claim_taken
      end

      context 'when the session left idle since it was loaded' do
        before do
          ::Ai::DuoWorkflows::Workflow.id_in(workflow.id).update_all(status: workflow.class.state_machine(:status)
            .states[:running].value)
        end

        it_behaves_like 'a busy session', :status_changed
      end

      context 'when starting the turn fails' do
        let(:start_result) { ServiceResponse.error(message: 'no runner', reason: :workload_failed) }

        it 'returns the error and frees the claim', :aggregate_failures do
          expect(result.reason).to eq(:workload_failed)
          expect(::Ai::DuoWorkflows::TurnClaim.new(workflow.id).obtain).to be(true)
        end
      end
    end

    context 'with run context and a source branch on CI' do
      subject(:result) do
        described_class.new(
          workflow, event: event,
          context: { additional_context: [{ 'Category' => 'issue' }], triggering_conversation: 'Why?' },
          source_branch: 'feature'
        ).execute
      end

      it 'forwards both to the CI start params' do
        expect(result).to be_success
        expect(::Ai::DuoWorkflows::StartWorkflowService).to have_received(:new).with(
          workflow: workflow,
          params: hash_including(
            additional_context: [{ 'Category' => 'issue' }], triggering_conversation: 'Why?', source_branch: 'feature'
          )
        )
      end
    end

    context 'with an unknown run context key' do
      it 'raises' do
        expect { described_class.new(workflow, event: event, context: { goal: 'x' }) }
          .to raise_error(ArgumentError, /goal/)
      end
    end

    context 'with an approval event carrying a text key' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :approval, approved: true, text: 'ignore me' } }

      it 'is invalid: approval carries no text channel', :aggregate_failures do
        expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

        expect(result).to be_error
        expect(result.reason).to eq(:invalid_event)
      end
    end

    context 'with an unsupported runtime override' do
      let(:workflow_definition) { 'developer/v1' }
      let(:runtime) { :workhorse }

      it 'fails before provisioning or starting a run', :aggregate_failures do
        expect(::Ai::ServiceAccountMemberAddService).not_to receive(:new)

        expect(result).to be_error
        expect(result.reason).to eq(:unsupported_environment)
      end
    end

    context 'with an MCP session of an agent that declares a workspace' do
      let(:workflow_definition) { 'orbit_agent/v1' }
      let(:runtime) { :workhorse }
      let(:workflow) do
        create(:duo_workflows_workflow, :created, user: user, project: project, source_type: :mcp,
          workflow_definition: workflow_definition)
      end

      it 'starts the run on Workhorse' do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

        expect(result).to be_success
      end

      context 'when mcp_all_foundational_agents_on_workhorse is off' do
        before do
          stub_feature_flags(mcp_all_foundational_agents_on_workhorse: false)
        end

        it 'refuses Workhorse' do
          expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

          expect(result.reason).to eq(:unsupported_environment)
        end
      end

      context 'when the session continues' do
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: user, project: project, source_type: :mcp,
            workflow_definition: workflow_definition)
        end

        let(:event) { { type: :input, text: 'And the failing job?' } }

        it 'resumes it on Workhorse' do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

          expect(result).to be_success
        end
      end
    end

    context 'when a continuation fails validation after the delivery claim was set' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition,
          messaging_callback_context: { 'adapter' => 'slack', 'session_url' => 'http://x' })
      end

      let(:event) { { type: :approval, approved: true } }
      let(:runtime) { :ci }

      before do
        workflow.claim_messaging_callback_delivery
      end

      it 'returns the error without reopening the previous turn\'s delivery gate', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:runtime_mismatch)
        expect(workflow.reload.messaging_callback_context['delivered_at']).to be_present
      end
    end

    context 'with an explicit continuation runtime that differs from the derived runtime' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :approval, approved: true, message: nil } }
      let(:runtime) { :ci }

      it 'returns :runtime_mismatch', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:runtime_mismatch)
      end
    end

    context 'with an unknown runtime override' do
      let(:runtime) { :bogus }

      it 'returns :runtime_unknown', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:runtime_unknown)
      end
    end

    context 'with an invalid event' do
      let(:event) { { type: :input, text: 'Fix the pipeline', extra: true } }

      it 'returns :invalid_event', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:invalid_event)
      end
    end

    context 'with an unresolvable flow runtime' do
      before do
        allow(::Ai::Catalog::CodingEnvironment).to receive(:resolve).and_return(nil)
      end

      it 'returns :runtime_unknown', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:runtime_unknown)
      end
    end

    context 'with a runtime override matching the derived last runtime' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :approval, approved: true, message: nil } }
      let(:runtime) { :workhorse }

      it 'continues on that runtime' do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

        expect(result).to be_success
      end
    end

    context 'when the run service itself fails' do
      let(:start_result) { ServiceResponse.error(message: 'nope', reason: :execute_workflow_failed) }

      it 'returns the error' do
        expect(result).to be_error
        expect(result.reason).to eq(:execute_workflow_failed)
      end
    end

    context 'when the CI workflow is not project-level' do
      let(:workflow) do
        create(:duo_workflows_workflow, :created, user: user, namespace: project.namespace,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:runtime) { :ci }

      it 'refuses the identity', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:unsupported_identity)
      end
    end

    context 'when the CI workflow has no service account' do
      let(:workflow) do
        create(:duo_workflows_workflow, :created, user: user, project: project,
          service_account: nil, workflow_definition: workflow_definition)
      end

      let(:runtime) { :ci }

      it 'refuses the identity', :aggregate_failures do
        expect(result).to be_error
        expect(result.reason).to eq(:unsupported_identity)
      end
    end

    context 'when service account provisioning fails' do
      let(:provision_membership) { true }
      let(:workflow) do
        create(:duo_workflows_workflow, :created, user: user, project: project, service_account: new_account,
          workflow_definition: workflow_definition)
      end

      before do
        allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_return(
          instance_double(::Ai::ServiceAccountMemberAddService,
            execute: ServiceResponse.error(message: 'member add failed'))
        )
      end

      it 'returns :service_account_error without starting the run', :aggregate_failures do
        expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

        expect(result).to be_error
        expect(result.reason).to eq(:service_account_error)
      end
    end

    context 'when the run acts as the service account on Workhorse' do
      let_it_be(:outsider_project) { create(:project) }
      let_it_be(:outsider_user) { create(:user, developer_of: outsider_project) }

      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :input_required, user: outsider_user, project: outsider_project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :input, text: 'Please continue' } }

      before do
        allow(Ability).to receive(:allowed?)
          .with(outsider_user, :execute_duo_workflow_in_ci, anything).and_return(true)
      end

      context 'when the service account is not a project member' do
        it 'refuses before resetting the run or enqueueing it', :aggregate_failures do
          expect(workflow).not_to receive(:reset_messaging_run!)
          expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

          expect(result).to be_error
          expect(result.reason).to eq(:service_account_error)
          expect(result.message).to eq(described_class::SERVICE_ACCOUNT_NOT_MEMBER_ERROR)
        end

        context 'when the caller provisions membership' do
          let(:provision_membership) { true }

          before do
            allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_call_original
          end

          it 'adds the service account, then enqueues the turn', :aggregate_failures do
            expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

            expect(result).to be_success
            expect(outsider_project.team.member?(service_account, Gitlab::Access::DEVELOPER)).to be(true)
          end
        end

        context 'when adding it succeeds but the account is still not a member' do
          let(:provision_membership) { true }

          it 'refuses instead of running', :aggregate_failures do
            expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

            expect(result).to be_error
            expect(result.reason).to eq(:service_account_error)
            expect(result.message).to eq(described_class::SERVICE_ACCOUNT_NOT_MEMBER_ERROR)
          end
        end
      end

      context 'when the service account is a project member' do
        let(:provision_membership) { true }

        before_all do
          outsider_project.add_developer(service_account)
        end

        it 'enqueues the turn without re-adding it', :aggregate_failures do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

          expect(result).to be_success
          expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
        end
      end

      context 'when the service account is only a Reporter' do
        let(:provision_membership) { true }
        let(:reporter_account) { create(:user, :service_account, reporter_of: outsider_project) }
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: outsider_user, project: outsider_project,
            service_account: reporter_account, workflow_definition: workflow_definition)
        end

        before do
          allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_call_original
        end

        it 'runs without changing the role a maintainer chose', :aggregate_failures do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

          expect(result).to be_success
          expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
          expect(outsider_project.team.max_member_access(reporter_account.id)).to eq(Gitlab::Access::REPORTER)
        end
      end

      context 'when the service account is blocked' do
        let(:blocked_account) { create(:user, :service_account, :blocked, developer_of: outsider_project) }
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: outsider_user, project: outsider_project,
            service_account: blocked_account, workflow_definition: workflow_definition)
        end

        it 'refuses, naming the block', :aggregate_failures do
          expect(result.reason).to eq(:service_account_error)
          expect(result.message).to eq(described_class::SERVICE_ACCOUNT_BLOCKED_ERROR)
        end
      end

      context 'when the service account is blocked and not a member' do
        let(:provision_membership) { true }
        let(:blocked_account) { create(:user, :service_account, :blocked) }
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: outsider_user, project: outsider_project,
            service_account: blocked_account, workflow_definition: workflow_definition)
        end

        it 'refuses before adding the membership', :aggregate_failures do
          expect(result.reason).to eq(:service_account_error)
          expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
          expect(outsider_project.member?(blocked_account)).to be(false)
        end
      end

      context 'when the service account is a Maintainer through the group' do
        let_it_be(:group) { create(:group) }
        let_it_be(:group_project) { create(:project, group: group) }
        let_it_be(:group_account) { create(:user, :service_account, maintainer_of: group) }

        let(:provision_membership) { true }
        let(:workflow) do
          create(:duo_workflows_workflow, :input_required, user: outsider_user, project: group_project,
            service_account: group_account, workflow_definition: workflow_definition)
        end

        before do
          allow(::Ai::ServiceAccountMemberAddService).to receive(:new).and_call_original
        end

        it 'enqueues the turn without adding a direct membership', :aggregate_failures do
          expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

          expect(result).to be_success
          expect(group_project.member(group_account)).to be_nil
        end
      end

      context 'when the project does not allow flow execution' do
        let(:provision_membership) { true }

        before do
          allow(Ability).to receive(:allowed?)
            .with(outsider_user, :execute_duo_workflow_in_ci, anything).and_return(false)
        end

        it 'refuses before adding the membership', :aggregate_failures do
          expect(::Ai::Messaging::ServerSideTurnWorker).not_to receive(:perform_async)

          expect(result).to be_error
          expect(result.reason).to eq(:feature_unavailable)
          expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
        end
      end
    end

    context 'when the CI service account is not a project member' do
      let_it_be(:outsider_project) { create(:project) }
      let_it_be(:outsider_user) { create(:user, developer_of: outsider_project) }

      let(:workflow) do
        create(:duo_workflows_workflow, :created, user: outsider_user, project: outsider_project,
          service_account: service_account, workflow_definition: workflow_definition)
      end

      before do
        allow(Ability).to receive(:allowed?)
          .with(outsider_user, :execute_duo_workflow_in_ci, anything).and_return(true)
      end

      it 'refuses before creating the pipeline, like a Workhorse run', :aggregate_failures do
        expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

        expect(result).to be_error
        expect(result.reason).to eq(:service_account_error)
        expect(result.message).to eq(described_class::SERVICE_ACCOUNT_NOT_MEMBER_ERROR)
      end
    end

    context 'when a Workhorse run acts as the user' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, namespace: project.namespace,
          service_account: nil, workflow_definition: workflow_definition)
      end

      let(:event) { { type: :approval, approved: true } }
      let(:provision_membership) { true }

      it 'neither provisions nor checks flow execution', :aggregate_failures do
        expect(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

        expect(result).to be_success
        expect(::Ai::ServiceAccountMemberAddService).not_to have_received(:new)
        expect(Ability).not_to have_received(:allowed?).with(user, :execute_duo_workflow_in_ci, anything)
      end
    end

    context 'when the service account enforces composite identity' do
      before do
        allow(service_account).to receive(:composite_identity_enforced?).and_return(true)
        ai_settings = instance_double(::Ai::Setting, duo_workflow_oauth_application: oauth_application)
        allow(::Ai::Setting).to receive(:for_organization_read_only).and_return(ai_settings)
        allow(::Gitlab::Auth::Identity).to receive(:link_from_web_request)
      end

      let(:oauth_application) { instance_double(Doorkeeper::Application) }

      it 'links the composite identity before starting', :aggregate_failures do
        expect(result).to be_success
        expect(::Gitlab::Auth::Identity).to have_received(:link_from_web_request).with(
          service_account: service_account, scoped_user: user
        )
      end

      context 'without an OAuth application configured' do
        let(:oauth_application) { nil }

        it 'skips the identity link and still runs', :aggregate_failures do
          expect(result).to be_success
          expect(::Gitlab::Auth::Identity).not_to have_received(:link_from_web_request)
        end
      end
    end

    context 'when the oauth token cannot be generated' do
      before do
        allow(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new).and_return(
          instance_double(
            ::Ai::DuoWorkflows::WorkflowContextGenerationService,
            generate_oauth_token_with_composite_identity_support: ServiceResponse.error(message: 'no token')
          )
        )
      end

      it 'returns the error without starting the run', :aggregate_failures do
        expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

        expect(result).to be_error
      end
    end

    context 'when the workflow token cannot be generated' do
      before do
        allow(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new).and_return(
          instance_double(
            ::Ai::DuoWorkflows::WorkflowContextGenerationService,
            generate_oauth_token_with_composite_identity_support: ServiceResponse.success(payload: {
              oauth_access_token: instance_double(Doorkeeper::AccessToken, plaintext_token: 'oauth-token')
            }),
            generate_workflow_token: ServiceResponse.error(message: 'no token')
          )
        )
      end

      it 'returns the error without starting the run', :aggregate_failures do
        expect(::Ai::DuoWorkflows::StartWorkflowService).not_to receive(:new)

        expect(result).to be_error
      end
    end

    # The session page and MCP continue a session without a surface: the callback context
    # keeps answering the turn its surface started, so the follow-up posts nothing there.
    context 'when a continuation follows a delivered turn' do
      let(:workflow_definition) { 'slack_assistant/v1' }
      let(:workflow) do
        create(:duo_workflows_workflow, :input_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition,
          messaging_callback_context: { 'adapter' => 'slack', 'session_url' => 'http://x' })
      end

      let(:event) { { type: :input, text: 'ok, fix it' } }

      before do
        workflow.claim_messaging_callback_delivery
        allow(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)
      end

      it 'leaves the turn\'s callback context as it is', :aggregate_failures do
        before_context = workflow.reload.messaging_callback_context

        expect(result).to be_success
        expect(workflow.reload.messaging_callback_context.except(*::Ai::Messaging::Adapters::Base::RUN_STATE_KEYS))
          .to eq(before_context)
      end
    end
  end

  describe 'the mailbox message of a first turn', :aggregate_failures do
    let_it_be(:other_project) { create(:project) }

    let(:goal) { 'Fix the pipeline' }
    let(:flow_version) { '^4.0.0' }
    let(:flow_config_id) { 'developer' }
    let(:flow_metadata_json) do
      ::Ai::DuoWorkflows::FlowMetadata.started(
        flow_config_id: flow_config_id, flow_config_schema_version: 'v1', flow_version: flow_version
      )
    end

    let(:environment) { :web }
    let(:workflow) do
      create(:duo_workflows_workflow, :created, user: user, project: project, service_account: service_account,
        workflow_definition: workflow_definition, goal: goal, flow_metadata_json: flow_metadata_json,
        environment: environment)
    end

    let(:event) { { type: :input, text: goal } }
    # What the session's mailbox held at the moment the CI start was called.
    let(:seen_at_start) { [] }

    def mailbox_rows
      workflow.events.mailbox_message.order(:id)
    end

    def queued_rows
      mailbox_rows.queued
    end

    before do
      stub_feature_flags(duo_workflow_mailbox_messages: project)

      start_service = instance_double(::Ai::DuoWorkflows::StartWorkflowService)
      allow(start_service).to receive(:execute) do
        seen_at_start.concat(queued_rows.pluck(:message))
        start_result
      end
      allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_service)

      resume_service = instance_double(::Ai::DuoWorkflows::ResumeWorkflowService)
      allow(resume_service).to receive(:execute) do
        seen_at_start.concat(queued_rows.pluck(:message))
        start_result
      end
      allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)
    end

    context 'when a Duo Developer session on the chat engine starts in CI' do
      it 'has one queued row with the goal before the CI start is called', :aggregate_failures do
        expect(result).to be_success

        expect(seen_at_start).to eq([goal])
        expect(mailbox_rows.count).to eq(1)
        row = mailbox_rows.first
        expect(row).to be_queued
        expect(row.message).to eq(goal)
        expect(row.correlation_id).to match(::Ai::DuoWorkflows::Event::UUID_REGEXP)
        expect(row.project_id).to eq(project.id)
      end

      it 'writes the text the CI job sends as its goal' do
        start_params = nil
        allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new) do |params:, **|
          start_params = params
          instance_double(::Ai::DuoWorkflows::StartWorkflowService, execute: start_result)
        end

        result

        expect(mailbox_rows.pluck(:message)).to eq([start_params[:goal]])
      end

      it 'takes a goal at the byte limit of the goal' do
        long_goal = '€' * (::Ai::DuoWorkflows::Workflow::GOAL_MAX_BYTESIZE / '€'.bytesize)
        workflow.update!(goal: long_goal)

        described_class.new(workflow, event: { type: :input, text: long_goal }).execute

        expect(mailbox_rows.pluck(:message)).to eq([long_goal])
      end
    end

    context 'when the session does not come from a pipeline' do
      # Such a session can be retried after a stop, so a stop must not be able to hand its message back.
      let(:environment) { :ide }

      it 'writes no row and starts as before' do
        expect(result).to be_success
        expect(mailbox_rows).to be_empty
      end
    end

    context 'when the feature flag is off' do
      it 'writes no row when the flag is off for everything' do
        stub_feature_flags(duo_workflow_mailbox_messages: false)

        expect(result).to be_success
        expect(mailbox_rows).to be_empty
      end

      it 'writes no row when the flag is on for another project only' do
        stub_feature_flags(duo_workflow_mailbox_messages: other_project)

        expect(result).to be_success
        expect(mailbox_rows).to be_empty
      end
    end

    context 'for the flow version the session runs' do
      context 'when Duo Developer is pinned to the old flow version' do
        let(:flow_version) { '^3.0.0' }

        it 'writes no row' do
          expect(result).to be_success
          expect(mailbox_rows).to be_empty
        end
      end

      context 'when the pinned version was narrowed to an exact 4.x version' do
        let(:flow_metadata_json) do
          ::Gitlab::Json.dump('flow_id' => 'developer', 'schema_version' => 'v1', 'flow_version' => '4.0.2',
            'flow_version_constraint' => '^4.0.0')
        end

        it 'writes the row' do
          expect(result).to be_success
          expect(mailbox_rows.count).to eq(1)
        end
      end

      context 'when the session has no pinned flow' do
        let(:flow_metadata_json) { nil }

        before do
          allow(::Ai::DuoWorkflows::FoundationalFlowStartParamsResolver).to receive(:call).and_return(
            { flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^3.0.0' }
          )
        end

        it 'writes no row' do
          expect(result).to be_success
          expect(mailbox_rows).to be_empty
        end
      end

      context 'when another flow runs in CI' do
        let(:workflow_definition) { 'code_review/v1' }
        let(:flow_config_id) { 'code_review' }
        let(:flow_version) { '^1.0.0' }

        it 'writes no row' do
          result

          expect(mailbox_rows).to be_empty
        end
      end
    end

    context 'when the start fails after the message is written' do
      context 'when the CI start answers an error' do
        let(:start_result) { ServiceResponse.error(message: 'Error in creating workload', reason: :workload_failure) }

        it 'leaves no queued row and answers the error' do
          expect(result).to be_error
          expect(result.reason).to eq(:workload_failure)
          expect(seen_at_start).to eq([goal])
          expect(queued_rows).to be_empty
        end
      end

      context 'when the CI start raises' do
        before do
          start_service = instance_double(::Ai::DuoWorkflows::StartWorkflowService)
          allow(start_service).to receive(:execute).and_raise(ActiveRecord::RecordInvalid)
          allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_service)
        end

        it 'leaves no queued row and lets the error through' do
          expect { result }.to raise_error(ActiveRecord::RecordInvalid)
          expect(queued_rows).to be_empty
        end

        context 'when removing the message also fails' do
          before do
            allow(::Ai::DuoWorkflows::Event).to receive(:remove_queued_mailbox_message)
              .and_raise(ActiveRecord::QueryCanceled)
          end

          it 'tracks that failure and lets the error of the start through' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(ActiveRecord::QueryCanceled), workflow_id: workflow.id)

            expect { result }.to raise_error(ActiveRecord::RecordInvalid)
          end
        end
      end

      context 'when the start answers an error after its pipeline exists' do
        let(:start_result) do
          ServiceResponse.error(message: 'Workload has already been taken', reason: :workflow_workload_failure)
        end

        it 'keeps the queued message for the job that runs' do
          expect(result).to be_error
          expect(queued_rows.pluck(:message)).to eq([goal])
        end
      end

      context 'when the job consumed the message before the start answered an error' do
        let(:start_result) { ServiceResponse.error(message: 'Error in creating workload', reason: :workload_failure) }

        before do
          start_service = instance_double(::Ai::DuoWorkflows::StartWorkflowService)
          allow(start_service).to receive(:execute) do
            queued_rows.update_all(event_status: Ai::DuoWorkflows::Event.event_statuses[:consumed])
            start_result
          end
          allow(::Ai::DuoWorkflows::StartWorkflowService).to receive(:new).and_return(start_service)
        end

        it 'keeps the consumed message' do
          expect(result).to be_error
          expect(mailbox_rows.pluck(:event_status)).to eq(['consumed'])
        end
      end

      context 'when a token for the CI job cannot be made' do
        before do
          context_service = instance_double(
            ::Ai::DuoWorkflows::WorkflowContextGenerationService,
            generate_oauth_token_with_composite_identity_support: ServiceResponse.error(message: 'no token'),
            duo_agent_platform_feature_setting: nil
          )
          allow(::Ai::DuoWorkflows::WorkflowContextGenerationService).to receive(:new).and_return(context_service)
        end

        it 'leaves no queued row' do
          expect(result).to be_error
          expect(queued_rows).to be_empty
        end
      end
    end

    context 'when the run is refused before it starts' do
      it 'writes no row when the user may not run the flow in CI' do
        allow(Ability).to receive(:allowed?).with(user, :execute_duo_workflow_in_ci, anything).and_return(false)

        expect(result).to be_error
        expect(mailbox_rows).to be_empty
      end

      it 'writes no row for an invalid event' do
        result = described_class.new(workflow, event: { type: :input, text: '' }).execute

        expect(result).to be_error
        expect(mailbox_rows).to be_empty
      end
    end

    context 'when a session that already ran is resumed' do
      let(:workflow) do
        create(:duo_workflows_workflow, :tool_call_approval_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition, goal: goal,
          flow_metadata_json: flow_metadata_json, environment: environment)
      end

      let(:event) { { type: :approval, approved: true, message: nil } }

      before do
        create(:duo_workflows_workload, workflow: workflow, project: project)
      end

      it 'writes no row for an approval' do
        result

        expect(mailbox_rows).to be_empty
      end
    end

    context 'when the user replies to a session that waits for input' do
      let(:workflow) do
        create(:duo_workflows_workflow, :input_required, user: user, project: project,
          service_account: service_account, workflow_definition: workflow_definition, goal: goal,
          flow_metadata_json: flow_metadata_json, environment: environment)
      end

      let(:event) { { type: :input, text: 'Use the other branch' } }

      before do
        create(:duo_workflows_workload, workflow: workflow, project: project)
      end

      it 'writes no row, the follow-up turn is not part of this change' do
        result

        expect(mailbox_rows).to be_empty
      end
    end

    context 'when the session has no goal' do
      let(:goal) { '' }
      let(:event) { { type: :input, text: 'Fix the pipeline' } }

      it 'writes no row, because a message without text cannot be delivered' do
        result

        expect(mailbox_rows).to be_empty
      end
    end

    context 'when the session runs on Workhorse' do
      let(:workflow_definition) { 'slack_assistant/v1' }

      it 'writes no row' do
        allow(::Ai::Messaging::ServerSideTurnWorker).to receive(:perform_async)

        result

        expect(mailbox_rows).to be_empty
      end
    end

    context 'when the start is sent twice for the same created session' do
      it 'keeps the first queued row and writes no second one' do
        described_class.new(workflow, event: event).execute
        first_row_id = queued_rows.pick(:id)
        described_class.new(workflow.reset, event: event).execute

        expect(queued_rows.pluck(:id)).to eq([first_row_id])
      end
    end
  end

  describe 'the mailbox message of a reply', :aggregate_failures, :clean_gitlab_redis_shared_state do
    let(:workflow) do
      create(:duo_workflows_workflow, :idle, user: user, project: project, service_account: service_account,
        workflow_definition: workflow_definition)
    end

    let(:event) { { type: :input, text: 'Also update the changelog' } }
    let(:pipeline_status) { :success }
    # What the session's mailbox held at the moment the CI start was called.
    let(:seen_at_start) { [] }

    def queued_rows
      workflow.events.queued_mailbox_messages
    end

    before do
      workload = create(:ci_workload, project: project,
        pipeline: create(:ci_pipeline, pipeline_status, project: project))
      workflow.workflows_workloads.create!(workload: workload, project: project)
      resume_service = instance_double(::Ai::DuoWorkflows::ResumeWorkflowService)
      allow(resume_service).to receive(:execute) do
        seen_at_start.concat(queued_rows.pluck(:message))
        start_result
      end
      allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(resume_service)
    end

    context 'when the session took its first message from the mailbox' do
      before do
        workflow.events.create!(event_type: :mailbox_message, event_status: :consumed, message: 'Fix the pipeline')
      end

      it 'has a queued row with the reply before the next turn starts' do
        expect(result).to be_success
        expect(seen_at_start).to eq(['Also update the changelog'])
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).to have_received(:new)
          .with(workflow: workflow, params: hash_including(goal: 'Also update the changelog'))
      end

      it 'writes the row whatever the flag says now' do
        stub_feature_flags(duo_workflow_mailbox_messages: false)

        expect(result).to be_success
        expect(seen_at_start).to eq(['Also update the changelog'])
      end

      it 'writes the reply next to a message that is still queued, so the turn delivers both' do
        workflow.events.create!(event_type: :mailbox_message, event_status: :queued, message: 'Lost earlier')

        expect(result).to be_success
        expect(seen_at_start).to eq(['Lost earlier', 'Also update the changelog'])
      end

      it 'removes the row when the start fails' do
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(
          instance_double(::Ai::DuoWorkflows::ResumeWorkflowService,
            execute: ServiceResponse.error(message: 'no runner', reason: :workload_failure))
        )

        expect(result).to be_error
        expect(queued_rows).to be_empty
      end

      it 'keeps the row when the start fails after the pipeline exists, since its job still runs' do
        allow(::Ai::DuoWorkflows::ResumeWorkflowService).to receive(:new).and_return(
          instance_double(::Ai::DuoWorkflows::ResumeWorkflowService,
            execute: ServiceResponse.error(message: 'no link', reason: :workflow_workload_failure))
        )

        expect(result).to be_error
        expect(queued_rows.pluck(:message)).to eq(['Also update the changelog'])
      end

      context 'when the previous job still runs' do
        let(:pipeline_status) { :running }

        it 'answers busy and writes no row' do
          expect(result.reason).to eq(:turn_in_progress)
          expect(queued_rows).to be_empty
        end
      end

      it 'writes no row when the run is refused after the claim' do
        allow(Ability).to receive(:allowed?).with(user, :execute_duo_workflow_in_ci, anything).and_return(false)

        expect(result).to be_error
        expect(queued_rows).to be_empty
      end

      it 'starts nothing when a stop came in before the write, and logs it' do
        allow(::Ai::DuoWorkflows::Event).to receive(:queue_reply_message!).and_return(nil)
        allow(::Gitlab::AppLogger).to receive(:info)

        expect(result.reason).to eq(:session_ended)
        expect(result.message).to eq(described_class::SESSION_ENDED_ERROR)
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to have_received(:new)
        expect(::Gitlab::AppLogger).to have_received(:info).with(hash_including(
          'message' => 'Duo session ended before the reply was stored',
          ::Labkit::Fields::DUO_WORKFLOW_ID => workflow.id
        ))
      end

      it 'answers busy and starts nothing when a stop or a save holds the session row' do
        allow(::Ai::DuoWorkflows::Event).to receive(:queue_reply_message!)
          .and_raise(::Ai::DuoWorkflows::Event::MailboxLockTimeoutError)

        expect(result.reason).to eq(:turn_in_progress)
        expect(result.message).to eq(described_class::TURN_IN_PROGRESS_ERROR)
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).not_to have_received(:new)
        expect(queued_rows).to be_empty
      end

      it 'asks the primary whether the session takes its messages from the mailbox' do
        read_on_primary = []
        allow(::Ai::DuoWorkflows::Event).to receive(:mailbox_messages?).and_wrap_original do |original, **kwargs|
          read_on_primary << ::Gitlab::Database::LoadBalancing::SessionMap
            .current(::Ai::DuoWorkflows::Event.load_balancer).use_primary?
          original.call(**kwargs)
        end
        # The setup's writes stick this thread to the primary. A request starts with no such stickiness.
        ::Gitlab::Database::LoadBalancing::SessionMap.clear_session

        expect(result).to be_success
        expect(read_on_primary).to eq([true])
      end
    end

    context 'when the session never had a mailbox message' do
      it 'writes no row and sends the reply as the goal' do
        expect(result).to be_success
        expect(workflow.events.mailbox_message).to be_empty
        expect(::Ai::DuoWorkflows::ResumeWorkflowService).to have_received(:new)
          .with(workflow: workflow, params: hash_including(goal: 'Also update the changelog'))
      end
    end
  end
end
