# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::GenerateWorkplanService, feature_category: :duo_agent_platform do
  include ExclusiveLeaseHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :small_repo, group: group) }
  let_it_be(:current_user) { create(:user, developer_of: project) }
  let_it_be(:work_item) { create(:work_item, project: project) }

  subject(:result) { described_class.new(work_item: work_item, current_user: current_user).execute }

  shared_examples 'tracks a refused request' do |reason|
    it "tracks a request failure event labelled #{reason}" do
      expect { result }.to trigger_internal_events('work_item_workplan_request_fail').with(
        category: ::Gitlab::WorkItems::Instrumentation::TrackingService.name,
        user: current_user,
        project: work_item.project,
        namespace: work_item.project&.project_namespace || work_item.namespace,
        additional_properties: {
          label: reason,
          property: 'generate',
          source: 'internal',
          work_item_id: work_item.id
        }
      )
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(workplan: false)
    end

    it 'returns a feature_disabled error', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:feature_disabled)
    end

    it_behaves_like 'tracks a refused request', 'feature_disabled'
  end

  context 'when the feature flag is enabled for the root group only' do
    before do
      stub_feature_flags(workplan: group)
    end

    it 'starts the flow' do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).to receive(:new)
        .and_return(instance_double(::Ai::DuoWorkflows::CreateAndStartWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: instance_double(::Ai::DuoWorkflows::Workflow) })))

      expect(result).to be_success
    end
  end

  context 'when the feature flag is enabled for the project only' do
    before do
      stub_feature_flags(workplan: project)
    end

    it 'returns a feature_disabled error', :aggregate_failures do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:feature_disabled)
    end
  end

  context 'when the work item has no project' do
    let_it_be(:work_item) { create(:work_item, :epic, namespace: group) }

    it 'returns a project_required error', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:project_required)
    end

    it_behaves_like 'tracks a refused request', 'project_required'
  end

  context 'when a workplan workflow is already running for the work item' do
    let_it_be(:running_workflow) do
      create(:duo_workflows_workflow, :running, work_item: work_item, project: project,
        workflow_definition: 'workplan/v1')
    end

    it 'returns a workflow_already_running error and does not start a new flow', :aggregate_failures do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:workflow_already_running)
    end

    it_behaves_like 'tracks a refused request', 'workflow_already_running'
  end

  context 'when another request is already generating a workplan for the work item' do
    before do
      stub_exclusive_lease_taken("duo_workflows_generate_workplan:#{work_item.id}", timeout: 2.minutes.to_i)
    end

    it 'returns a workflow_already_running error and does not start a new flow', :aggregate_failures do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).not_to receive(:new)

      expect(result).to be_error
      expect(result.reason).to eq(:workflow_already_running)
    end
  end

  context 'when the project has no default branch (e.g. an empty repository)' do
    before do
      allow(project).to receive(:default_branch).and_return(nil)
    end

    it 'returns the invalid_source_branch error instead of raising', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:invalid_source_branch)
      expect(result.message).to eq('Source branch cannot be blank')
    end

    it_behaves_like 'tracks a refused request', 'invalid_source_branch'
  end

  context 'when starting the flow fails without a reason' do
    before do
      allow_next_instance_of(::Ai::DuoWorkflows::CreateAndStartWorkflowService) do |service|
        allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'Something went wrong'))
      end
    end

    it_behaves_like 'tracks a refused request', 'unknown'
  end

  context 'when a previous workplan workflow for the work item has already finished' do
    let_it_be(:finished_workflow) do
      create(:duo_workflows_workflow, :finished, work_item: work_item, project: project,
        workflow_definition: 'workplan/v1')
    end

    it 'starts a new flow' do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).to receive(:new)
        .and_return(instance_double(::Ai::DuoWorkflows::CreateAndStartWorkflowService,
          execute: ServiceResponse.success(payload: { workflow: finished_workflow })))

      expect(result).to be_success
    end
  end

  context 'when enabled and the workplan flow is available' do
    let(:workflow) { instance_double(::Ai::DuoWorkflows::Workflow) }
    let(:downstream) { instance_double(::Ai::DuoWorkflows::CreateAndStartWorkflowService) }
    let(:success_response) { ServiceResponse.success(payload: { workflow: workflow }) }

    it 'starts the workplan flow with a goal built from the work item', :aggregate_failures do
      expect(::Ai::DuoWorkflows::CreateAndStartWorkflowService).to receive(:new) do |**kwargs|
        expect(kwargs[:container]).to eq(project)
        expect(kwargs[:current_user]).to eq(current_user)
        expect(kwargs[:source_branch]).to eq(project.default_branch)
        expect(kwargs[:workflow_definition].foundational_flow_reference).to eq('workplan/v1')
        expect(kwargs[:goal]).to include(Gitlab::UrlBuilder.build(work_item))
        expect(kwargs[:source_type]).to eq(:work_item_workplan)
        downstream
      end
      allow(downstream).to receive(:execute).and_return(success_response)

      expect(result).to be_success
      expect(result.payload[:workflow]).to eq(workflow)
    end

    it 'does not track a request failure event' do
      allow(::Ai::DuoWorkflows::CreateAndStartWorkflowService).to receive(:new).and_return(downstream)
      allow(downstream).to receive(:execute).and_return(success_response)

      expect { result }.not_to trigger_internal_events('work_item_workplan_request_fail')
    end
  end
end
