# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::RemoveProjectFoundationalFlowsService, feature_category: :ai_abstraction_layer do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:other_project) { create(:project, group: group) }
  let_it_be(:flow) do
    create(:ai_catalog_item, :flow, :with_foundational_flow_reference, organization: group.organization)
  end

  let_it_be(:other_flow) do
    create(:ai_catalog_item, :flow, :with_foundational_flow_reference, organization: group.organization)
  end

  let_it_be(:service_account) { create(:user, :service_account, provisioned_by_group: group) }
  let_it_be(:other_service_account) { create(:user, :service_account, provisioned_by_group: group) }
  let_it_be(:parent_consumer) do
    create(:ai_catalog_item_consumer, group: group, item: flow, service_account: service_account)
  end

  let_it_be(:other_parent_consumer) do
    create(:ai_catalog_item_consumer, group: group, item: other_flow, service_account: other_service_account)
  end

  let(:projects) { [project] }
  let(:catalog_item_ids) { [flow.id] }
  let(:current_user) { user }

  subject(:execute) do
    described_class.new(projects, catalog_item_ids: catalog_item_ids, current_user: current_user).execute
  end

  def add_flow(project, item, parent)
    create(:ai_catalog_item_consumer, project: project, item: item, parent_item_consumer: parent)
    project.add_developer(parent.service_account)
  end

  def service_account_member?(project, service_account)
    project.members.exists?(user: service_account)
  end

  before do
    add_flow(project, flow, parent_consumer)
    add_flow(project, other_flow, other_parent_consumer)
    add_flow(other_project, flow, parent_consumer)
  end

  it 'removes the consumer and its trigger for the given flows', :aggregate_failures do
    create(:ai_flow_trigger, project: project, user: nil, config_path: nil,
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]],
      ai_catalog_item_consumer: project.configured_ai_catalog_items.for_catalog_items(flow.id).first)

    expect { execute }.to change { project.configured_ai_catalog_items.for_catalog_items(flow.id).count }.from(1).to(0)
      .and change { project.ai_flow_triggers.count }.from(1).to(0)
  end

  it 'removes the service account membership' do
    execute

    expect(service_account_member?(project, service_account)).to be(false)
  end

  it 'keeps other flows, and the same flow in other projects', :aggregate_failures do
    execute

    expect(project.configured_ai_catalog_items.for_catalog_items(other_flow.id)).to exist
    expect(service_account_member?(project, other_service_account)).to be(true)
    expect(other_project.configured_ai_catalog_items.for_catalog_items(flow.id)).to exist
    expect(service_account_member?(other_project, service_account)).to be(true)
  end

  it 'removes memberships with authorization skipped' do
    expect(Members::DestroyService).to receive(:new)
      .with(
        an_instance_of(ProjectMember),
        hash_including(current_user: user, skip_authorization: true, skip_subresources: true)
      )
      .and_call_original

    execute
  end

  it 'keeps a membership another consumer still needs' do
    allow(Ai::Catalog::ItemConsumer).to receive(:service_account_needed_for_project?).and_call_original
    allow(Ai::Catalog::ItemConsumer).to receive(:service_account_needed_for_project?)
      .with(service_account.id, project.id).and_return(true)

    execute

    expect(service_account_member?(project, service_account)).to be(true)
  end

  context 'when current_user is nil' do
    let(:current_user) { nil }

    it 'removes the membership as a system removal' do
      execute

      expect(service_account_member?(project, service_account)).to be(false)
    end
  end

  it 'removes the membership on a retry after a partial failure', :aggregate_failures do
    raised = false
    allow_next_instance_of(Members::DestroyService) do |destroy_service|
      allow(destroy_service).to receive(:execute).and_wrap_original do |method|
        next method.call if raised

        raised = true
        raise ActiveRecord::StatementInvalid, 'connection lost'
      end
    end

    expect { execute }.to raise_error(ActiveRecord::StatementInvalid)
    expect(project.configured_ai_catalog_items.for_catalog_items(flow.id)).not_to exist

    described_class.new(projects, catalog_item_ids: catalog_item_ids, current_user: current_user).execute

    expect(service_account_member?(project, service_account)).to be(false)
  end

  context 'when the project has memberships but no consumers for the flows' do
    let_it_be(:project_without_consumers) { create(:project, group: group) }

    let(:projects) { [project_without_consumers] }

    before_all do
      project_without_consumers.add_developer(service_account)
      project_without_consumers.add_developer(other_service_account)
    end

    it "removes the membership of the root group's service account for the flows" do
      execute

      expect(service_account_member?(project_without_consumers, service_account)).to be(false)
    end

    it 'keeps memberships of service accounts for other flows' do
      execute

      expect(service_account_member?(project_without_consumers, other_service_account)).to be(true)
    end

    context 'when the root service account IDs are given' do
      subject(:execute) do
        described_class.new(
          projects, catalog_item_ids: catalog_item_ids, current_user: current_user,
          root_service_account_ids: [service_account.id]
        ).execute
      end

      it 'removes their memberships without looking them up', :aggregate_failures do
        expect(Ai::Catalog::ItemConsumer).not_to receive(:for_groups_with_service_account)

        execute

        expect(service_account_member?(project_without_consumers, service_account)).to be(false)
        expect(service_account_member?(project_without_consumers, other_service_account)).to be(true)
      end
    end
  end

  context 'when there are no projects' do
    let(:projects) { [] }

    it 'does nothing' do
      expect(Ai::Catalog::ItemConsumer).not_to receive(:for_projects)

      execute
    end
  end

  context 'when there are no flows' do
    let(:catalog_item_ids) { [] }

    it 'does nothing' do
      expect(Ai::Catalog::ItemConsumer).not_to receive(:for_projects)

      execute
    end
  end
end
