# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggers::FixLoop, feature_category: :dap_triggers do
  include Ai::Catalog::TestHelpers

  let_it_be(:project) { create(:project, :in_group) }

  def create_project_trigger(reference: 'developer/v1', **attributes)
    item = create(:ai_catalog_item, :flow, :public, foundational_flow_reference: reference)

    create(:ai_flow_trigger, :for_catalog_consumer,
      project: project,
      ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item),
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]],
      **attributes)
  end

  def create_inherited_trigger
    item = create(:ai_catalog_item, :flow, :public, foundational_flow_reference: 'developer/v1')

    create(:ai_flow_trigger, :for_inheritance_consumer,
      group: project.root_ancestor,
      ai_catalog_item_consumer: create(:ai_catalog_item_consumer, :inheritance, group: project.root_ancestor,
        item: item),
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:merge_request]])
  end

  def action_filter(action)
    rule = { 'field' => 'action', 'operator' => 'eq', 'value' => action }

    { 'merge_request' => { 'match' => 'all', 'rules' => [rule] } }
  end

  describe '.applies_to?' do
    it 'is true for a Duo Developer flow trigger' do
      flow_trigger = instance_double(Ai::FlowTrigger, developer_flow?: true)

      expect(described_class.applies_to?(flow_trigger)).to be(true)
    end

    it 'is false for a flow trigger of another flow' do
      flow_trigger = instance_double(Ai::FlowTrigger, developer_flow?: false)

      expect(described_class.applies_to?(flow_trigger)).to be(false)
    end
  end

  describe '.flow_trigger_for' do
    subject(:flow_trigger) { described_class.flow_trigger_for(merge_request) }

    let_it_be_with_reload(:merge_request) { create(:merge_request, source_project: project) }

    it 'returns the first active Duo Developer flow trigger that a request for changes starts' do
      create_project_trigger(active: false)
      create_project_trigger(reference: nil)
      create_project_trigger(filter: action_filter('approved'))
      first_trigger = create_project_trigger(filter: action_filter('requested_changes'))
      create_project_trigger

      expect(flow_trigger).to eq(first_trigger)
    end

    it 'returns a flow trigger that the top-level group passes on' do
      inherited_trigger = create_inherited_trigger

      expect(flow_trigger).to eq(inherited_trigger)
    end

    it 'is nil when no flow trigger starts a fix run' do
      create_project_trigger(filter: action_filter('approved'))

      expect(flow_trigger).to be_nil
    end

    context 'with another action' do
      subject(:flow_trigger) { described_class.flow_trigger_for(merge_request, action: 'pipeline_failed') }

      it 'returns the first flow trigger that the action starts' do
        create_project_trigger(filter: action_filter('requested_changes'))
        pipeline_trigger = create_project_trigger(filter: action_filter('pipeline_failed'))

        expect(flow_trigger).to eq(pipeline_trigger)
      end
    end

    context 'with the Software Factory scope in the filter' do
      let!(:scoped_trigger) do
        rules = [
          { 'field' => 'action', 'operator' => 'in', 'value' => ['requested_changes'] },
          { 'field' => 'created_by_flow', 'operator' => 'in', 'value' => [true] },
          { 'field' => 'draft', 'operator' => 'in', 'value' => [false] }
        ]

        create_project_trigger(filter: { 'merge_request' => { 'rules' => rules } })
      end

      it 'is nil for a merge request that no flow created' do
        expect(flow_trigger).to be_nil
      end

      context 'when a flow created the merge request' do
        before do
          create(:duo_workflows_workflow_merge_request,
            workflow: create(:duo_workflows_workflow, project: project),
            merge_request: merge_request, project: project, link_type: :created)
        end

        it 'returns the flow trigger' do
          expect(flow_trigger).to eq(scoped_trigger)
        end

        it 'is nil for a draft' do
          merge_request.update!(title: 'Draft: scoped')

          expect(flow_trigger).to be_nil
        end
      end
    end
  end

  describe '.lease_key' do
    it 'keeps the key of the requested-changes worker' do
      merge_request = build_stubbed(:merge_request)

      expect(described_class.lease_key(merge_request)).to eq(
        "ai/catalog/flows/execute_merge_request_requested_changes_workflow_triggers_worker:#{merge_request.id}"
      )
    end
  end

  describe '.add_inherited_service_account' do
    subject(:add_service_account) { described_class.add_inherited_service_account(flow_trigger, project) }

    context 'with a flow trigger of the project' do
      let(:flow_trigger) { create_project_trigger }

      it 'does not add the service account to the project' do
        expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

        add_service_account
      end
    end

    # The top-level group can pass on a custom flow, not a foundational flow.
    context 'with a flow trigger that the top-level group passes on' do
      let(:flow_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer, group: project.root_ancestor) }

      before do
        stub_stage_checks(project, flows: true)
      end

      it 'adds the service account to the project' do
        add_service_account

        expect(project.member(flow_trigger.service_account)).to be_present
      end

      context 'when the service account does not join the project' do
        before do
          allow_next_instance_of(Ai::Catalog::AddServiceAccountToProjectService) do |service|
            allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'Lock not obtained'))
          end
        end

        it 'returns the error' do
          expect(add_service_account).to be_error.and have_attributes(message: 'Lock not obtained')
        end
      end

      context 'when the flow trigger has no service account' do
        before do
          Ai::Catalog::ItemConsumer.id_in(flow_trigger.ai_catalog_item_consumer_id).update_all(service_account_id: nil)
          flow_trigger.reload
        end

        it 'does not add a service account to the project' do
          expect(Ai::Catalog::AddServiceAccountToProjectService).not_to receive(:new)

          add_service_account
        end
      end
    end
  end
end
