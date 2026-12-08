# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::SendWorkItemService, :aggregate_failures, feature_category: :dap_triggers do
  let_it_be(:group) { create(:group) }
  let_it_be(:path) { Gitlab::Ai::DapFactory::Configuration::PATH }
  let_it_be(:project) do
    create(:project, :custom_repo, group: group,
      files: { path => { 'status' => { 'triage' => 'In progress' } }.to_yaml })
  end

  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:guest) { create(:user, guest_of: project) }
  let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

  let(:current_user) { developer }

  subject(:execute) { described_class.new(work_item, current_user: current_user).execute }

  before do
    stub_licensed_features(ai_workflows: true, work_item_status: true)
    stub_ee_application_setting(duo_features_enabled: true)
    allow(Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
  end

  def create_automation(project, status)
    create(:ai_flow_trigger, project: project, event_types: [Ai::FlowTrigger::EVENT_TYPES[:work_item]],
      filter: {
        'work_item' => {
          'match' => 'all',
          'rules' => [
            { 'field' => 'action', 'operator' => 'in', 'value' => ['status_changed'] },
            { 'field' => 'status.name', 'operator' => 'in', 'value' => [status] }
          ]
        }
      })
  end

  def set_status(work_item, name)
    status_id = WorkItems::Statuses::SystemDefined::Status.find_by_name(name).id
    create(:work_item_current_status, work_item_id: work_item.id, system_defined_status_id: status_id)
    work_item.reload
  end

  def status_name
    WorkItem.find(work_item.id).status_with_fallback&.name
  end

  shared_examples 'a refusal that changes nothing' do |reason|
    it "returns a #{reason} error, and does not turn on AI planning or change the status" do
      expect { execute }.not_to change { [work_item.reload.ai_planning_enabled?, status_name] }

      expect(execute).to be_error
      expect(execute.reason).to eq(reason)
      expect(execute.message).to be_present
    end
  end

  context 'when an active automation starts on the triage status' do
    before_all do
      create_automation(project, 'In progress')
    end

    it 'turns on AI planning, then sets the triage status' do
      expect(execute).to be_success
      expect(execute.payload[:work_item]).to eq(work_item)
      expect(work_item.reload).to be_ai_planning_enabled
      expect(work_item.agent_plan).not_to be_has_content
      expect(status_name).to eq('In progress')
    end

    it 'tracks the AI planning enable event' do
      expect { execute }.to trigger_internal_events('enable_work_item_ai_planning').with(
        category: ::Gitlab::WorkItems::Instrumentation::TrackingService.name,
        user: current_user,
        project: project,
        namespace: project.project_namespace,
        additional_properties: {
          label: 'software_factory',
          property: work_item.namespace.user_role(current_user),
          source: 'internal',
          work_item_id: work_item.id
        }
      )
    end

    # The trigger worker reads AI planning when it handles the event, so a factory-only automation must start.
    it 'starts an automation with the software_factory_enabled rule from the published event' do
      factory_only = create(:ai_flow_trigger, project: project, event_types: [Ai::FlowTrigger::EVENT_TYPES[:work_item]],
        filter: { 'work_item' => { 'rules' => [
          { 'field' => 'status.name', 'operator' => 'in', 'value' => ['In progress'] },
          { 'field' => 'software_factory_enabled', 'operator' => 'in', 'value' => [true] }
        ] } })
      run_service = instance_double(Ai::FlowTriggers::RunService, execute: ServiceResponse.success)
      allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
      events = []
      allow(Gitlab::EventStore).to receive(:publish).and_wrap_original do |original, event|
        events << event
        original.call(event)
      end

      execute
      status_event = events.find { |event| event.is_a?(WorkItems::StatusChangedEvent) }
      Ai::Catalog::Flows::ExecuteWorkItemStatusChangedWorkflowTriggersWorker.new.handle_event(status_event)

      expect(Ai::FlowTriggers::RunService).to have_received(:new).with(hash_including(flow_trigger: factory_only))
    end

    context 'when a Workplan already turned on AI planning' do
      before do
        WorkItems::AgentPlan.enable_ai_planning_for(work_item)
      end

      it 'sets the triage status' do
        expect(execute).to be_success
        expect(status_name).to eq('In progress')
      end

      it 'does not track the AI planning enable event' do
        expect { execute }.not_to trigger_internal_events('enable_work_item_ai_planning')
      end
    end

    context 'when the user cannot update the work item' do
      let(:current_user) { guest }

      it_behaves_like 'a refusal that changes nothing', :forbidden
    end

    context 'when the user can update the work item but cannot set its status' do
      let_it_be(:work_item) { create(:work_item, :issue, project: project, author: guest) }
      let(:current_user) { guest }

      it_behaves_like 'a refusal that changes nothing', :forbidden
    end

    context 'when the Software Factory is not available' do
      before do
        stub_feature_flags(dap_software_factory: false)
      end

      it_behaves_like 'a refusal that changes nothing', :not_available
    end

    context 'when the work item is closed' do
      before do
        work_item.close!
      end

      it_behaves_like 'a refusal that changes nothing', :closed
    end

    context 'when the work item is in the factory' do
      before do
        WorkItems::AgentPlan.enable_ai_planning_for(work_item)
        set_status(work_item, 'In progress')
      end

      it 'returns an in_factory error' do
        expect(execute).to be_error
        expect(execute.reason).to eq(:in_factory)
      end
    end

    context 'when a flow sends the work item' do
      let_it_be(:service_account) { create(:composite_identity_service_account_for_project, project: project) }
      let(:current_user) { service_account }

      before do
        ::Gitlab::Auth::Identity.link_from_scoped_user(service_account, developer, context: :authentication)
      end

      context 'when flow chaining is off for the top-level group', :request_store do
        before do
          stub_feature_flags(ai_flow_trigger_chaining: false)
        end

        it_behaves_like 'a refusal that changes nothing', :flow_without_chaining
      end

      context 'when flow chaining is on, but the request names no workflow that the flow can update',
        :request_store do
        before do
          stub_feature_flags(ai_flow_trigger_chaining: true)
        end

        it_behaves_like 'a refusal that changes nothing', :flow_without_chaining
      end

      context 'when flow chaining is on, and the request names the workflow of the flow', :request_store do
        let_it_be(:parent_workflow) do
          create(:duo_workflows_workflow, project: project, user: developer, service_account: service_account)
        end

        # The workflow policy has its own specs. Here the request and the event must both name the workflow.
        before do
          stub_feature_flags(ai_flow_trigger_chaining: true)
          allow(Ai::FlowTriggers::CallerContext).to receive(:authorized_parent_workflow) do |workflow_id, user|
            parent_workflow if workflow_id.to_s == parent_workflow.id.to_s && user == service_account
          end
        end

        it 'turns on AI planning and sets the triage status, and the worker starts triage as a chained run' do
          run_service = instance_double(Ai::FlowTriggers::RunService, execute: ServiceResponse.success)
          allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
          events = []
          allow(Gitlab::EventStore).to receive(:publish).and_wrap_original do |original, event|
            events << event
            original.call(event)
          end

          result = Gitlab::ApplicationContext.with_context(duo_workflow_id: parent_workflow.id.to_s) { execute }

          expect(result).to be_success
          expect(work_item.reload).to be_ai_planning_enabled
          expect(status_name).to eq('In progress')

          status_event = events.find { |event| event.is_a?(WorkItems::StatusChangedEvent) }
          Ai::Catalog::Flows::ExecuteWorkItemStatusChangedWorkflowTriggersWorker.new.handle_event(status_event)

          expect(Ai::FlowTriggers::RunService).to have_received(:new)
            .with(hash_including(parent_workflow: parent_workflow))
        end
      end
    end

    context 'when the work item already has the triage status, without AI planning' do
      before do
        set_status(work_item, 'In progress')
      end

      it_behaves_like 'a refusal that changes nothing', :status_unchanged
    end

    it 'counts the send once toward the rate limit of work item updates' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original

      expect(execute).to be_success
      expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?)
        .with(:work_item_update, hash_including(scope: { user: developer })).once
    end

    context 'when the user reached the rate limit of work item updates' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:work_item_update, hash_including(scope: { user: developer })).and_return(true)
      end

      it 'raises before it turns on AI planning or changes the status' do
        expect { execute }.to raise_error(RateLimitedService::RateLimitedError)
        expect(work_item.reload).not_to be_ai_planning_enabled
        expect(status_name).not_to eq('In progress')
      end
    end

    context 'when GitLab cannot turn on AI planning' do
      before do
        agent_plan = build(:work_item_agent_plan, work_item: work_item)
        agent_plan.errors.add(:base, 'Boom')
        allow(WorkItems::AgentPlan).to receive(:enable_ai_planning_for).with(work_item).and_return(agent_plan)
      end

      it 'returns the error, and does not change the status' do
        expect { execute }.not_to change { status_name }

        expect(execute.reason).to eq(:ai_planning_not_enabled)
        expect(execute.message).to eq('Boom')
      end
    end

    context 'when the status update fails' do
      before do
        allow_next_instance_of(WorkItems::UpdateService) do |service|
          allow(service).to receive(:execute).and_return({ status: :error, message: ['Status is locked'] })
        end
      end

      it 'returns the error of the update' do
        expect(execute.reason).to eq(:status_not_set)
        expect(execute.message).to eq('Status is locked')
      end
    end

    context 'when only the first status update fails' do
      before do
        failed = false
        allow(WorkItems::UpdateService).to receive(:new).and_wrap_original do |original, **kwargs|
          original.call(**kwargs).tap do |service|
            next if failed

            failed = true
            allow(service).to receive(:execute).and_return({ status: :error, message: ['Status is locked'] })
          end
        end
      end

      it 'keeps AI planning on, so a second send sets the status' do
        expect(execute).to be_error
        expect(work_item.reload).to be_ai_planning_enabled

        expect(described_class.new(work_item.reset, current_user: current_user).execute).to be_success
        expect(status_name).to eq('In progress')
      end
    end

    context 'when the status update succeeds without the triage status' do
      before do
        allow_next_instance_of(WorkItems::UpdateService) do |service|
          allow(service).to receive(:execute).and_return({ status: :success, work_item: work_item })
        end
      end

      it 'returns a status_not_set error' do
        expect(execute.reason).to eq(:status_not_set)
        expect(execute.message).to include('In progress')
      end
    end
  end

  context 'when no active automation starts on the triage status' do
    before_all do
      create_automation(project, 'Done')
    end

    it_behaves_like 'a refusal that changes nothing', :no_automation
  end

  context 'when the project has no factory file' do
    let_it_be(:project) { create(:project, :repository, group: group, developers: developer) }
    let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

    before_all do
      create_automation(project, 'In progress')
    end

    it_behaves_like 'a refusal that changes nothing', :not_set_up
  end

  context 'when the factory file has an error in a stage other than triage' do
    let_it_be(:project) do
      create(:project, :custom_repo, group: group, developers: developer,
        files: { path => { 'status' => { 'triage' => 'In progress', 'build' => 'No such status' } }.to_yaml })
    end

    let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

    before_all do
      create_automation(project, 'In progress')
    end

    it_behaves_like 'a refusal that changes nothing', :invalid_file
  end

  context 'when the factory file has no triage status' do
    let_it_be(:project) do
      create(:project, :custom_repo, group: group, developers: developer,
        files: { path => { 'status' => { 'build' => 'In progress' } }.to_yaml })
    end

    let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

    it_behaves_like 'a refusal that changes nothing', :not_set_up
  end

  context 'when the triage status is a closed status' do
    let_it_be(:project) do
      create(:project, :custom_repo, group: group, developers: developer,
        files: { path => { 'status' => { 'triage' => 'Done' } }.to_yaml })
    end

    let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

    before_all do
      create_automation(project, 'Done')
    end

    it_behaves_like 'a refusal that changes nothing', :invalid_status
  end

  context 'when the triage status is not a status of the work item type' do
    let_it_be(:other_group) { create(:group) }
    let_it_be(:project) do
      create(:project, :custom_repo, group: other_group, developers: developer,
        files: { path => { 'status' => { 'triage' => 'Start' } }.to_yaml })
    end

    let_it_be_with_reload(:work_item) { create(:work_item, :issue, project: project) }

    # The lifecycle factories need the work_item_status license, so they run after the license stub.
    before do
      create(:work_item_custom_lifecycle, :for_issues, namespace: other_group)
      start = create(:work_item_custom_status, :open, namespace: other_group, name: 'Start')
      create(:work_item_custom_lifecycle, :for_tasks, namespace: other_group, default_open_status: start)
      create_automation(project, 'Start')
    end

    it_behaves_like 'a refusal that changes nothing', :invalid_status
  end
end
