# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Flows::RemoveGroupFoundationalFlowsService, feature_category: :ai_abstraction_layer do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:flow) do
    create(:ai_catalog_item, :flow, :with_foundational_flow_reference, organization: group.organization)
  end

  let_it_be(:other_flow) do
    create(:ai_catalog_item, :flow, :with_foundational_flow_reference, organization: group.organization)
  end

  let_it_be(:service_account) { create(:user, :service_account, provisioned_by_group: group) }
  let_it_be(:other_service_account) { create(:user, :service_account, provisioned_by_group: group) }

  let!(:group_consumer) do
    create(:ai_catalog_item_consumer, group: group, item: flow, service_account: service_account)
  end

  let!(:other_group_consumer) do
    create(:ai_catalog_item_consumer, group: group, item: other_flow, service_account: other_service_account)
  end

  let(:catalog_item_ids) { [flow.id] }
  let(:current_user) { user }

  subject(:execute) do
    described_class.new(group, catalog_item_ids: catalog_item_ids, current_user: current_user).execute
  end

  it 'removes the group consumer, and its project consumers and triggers', :aggregate_failures do
    project_consumer = create(:ai_catalog_item_consumer, project: project, item: flow,
      parent_item_consumer: group_consumer)
    create(:ai_flow_trigger, project: project, user: nil, config_path: nil,
      event_types: [Ai::FlowTrigger::EVENT_TYPES[:pipeline_hooks]], ai_catalog_item_consumer: project_consumer)

    expect { execute }.to change { group.configured_ai_catalog_items.for_catalog_items(flow.id).count }.from(1).to(0)
      .and change { project.configured_ai_catalog_items.count }.from(1).to(0)
      .and change { project.ai_flow_triggers.count }.from(1).to(0)
  end

  it 'keeps the group consumers of other flows' do
    execute

    expect(group.configured_ai_catalog_items.for_catalog_items(other_flow.id)).to exist
  end

  it 'queues removal of the service account members across the hierarchy' do
    expect(Ai::Catalog::DeleteServiceAccountMembersFromHierarchyWorker)
      .to receive(:perform_async).with(user.id, service_account.id, group.id, { 'skip_authorization' => true })

    execute
  end

  it 'queues removal of the service account members after the transaction commits when run inside one',
    :clean_gitlab_redis_queues_metadata do
    jobs = Ai::Catalog::DeleteServiceAccountMembersFromHierarchyWorker.jobs

    expect do
      ApplicationRecord.transaction do
        expect { execute }.not_to change { jobs.size }
      end
    end.to change { jobs.size }.by(1)
  end

  context 'when the group consumer has no service account' do
    before do
      group_consumer.update_column(:service_account_id, nil)
    end

    it 'removes the consumer without queuing member removal' do
      expect(Ai::Catalog::DeleteServiceAccountMembersFromHierarchyWorker).not_to receive(:perform_async)

      expect { execute }.to change { group.configured_ai_catalog_items.for_catalog_items(flow.id).count }.from(1).to(0)
    end
  end

  context 'when current_user is nil' do
    let(:current_user) { nil }

    it 'queues removal of the service account members without a user' do
      expect(Ai::Catalog::DeleteServiceAccountMembersFromHierarchyWorker)
        .to receive(:perform_async).with(nil, service_account.id, group.id, { 'skip_authorization' => true })

      execute
    end
  end

  context 'when there are no flows' do
    let(:catalog_item_ids) { [] }

    it 'does nothing' do
      expect { execute }.not_to change { group.configured_ai_catalog_items.count }
    end
  end
end
