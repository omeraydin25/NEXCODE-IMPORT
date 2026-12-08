# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe RemoveOrphanedReadinessScoreFoundationalFlow,
  migration: :gitlab_main_org,
  feature_category: :duo_agent_platform do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:projects) { table(:projects) }
  let(:ai_catalog_items) { table(:ai_catalog_items) }
  let(:ai_catalog_item_versions) { table(:ai_catalog_item_versions) }
  let(:ai_catalog_item_consumers) { table(:ai_catalog_item_consumers) }
  let(:ai_flow_triggers) { table(:ai_flow_triggers) }
  let(:enabled_foundational_flows) { table(:enabled_foundational_flows) }
  let(:duo_workflows_workflows) { table(:duo_workflows_workflows) }
  let(:users) { table(:users) }
  let!(:organization) { organizations.create!(name: 'Organization 1', path: 'organization-1') }
  let!(:namespace) do
    namespaces.create!(name: 'namespace', path: 'namespace', type: 'Group', organization_id: organization.id)
  end

  let!(:project) do
    projects.create!(name: 'project', path: 'project', namespace_id: namespace.id,
      project_namespace_id: namespace.id, organization_id: organization.id)
  end

  let!(:user) do
    users.create!(email: 'test@gitlab.com', username: 'test', projects_limit: 10,
      organization_id: organization.id, user_type: 3)
  end

  def create_flow_item(name, reference)
    ai_catalog_items.create!(
      name: name,
      description: "#{name} flow",
      visibility: 2,
      organization_id: organization.id,
      item_type: 2,
      foundational_flow_reference: reference
    )
  end

  def create_version(item)
    ai_catalog_item_versions.create!(
      ai_catalog_item_id: item.id, organization_id: organization.id, schema_version: 1, version: '1.0.0'
    )
  end

  def create_consumer(item, **attributes)
    defaults = { ai_catalog_item_id: item.id, project_id: project.id, kind: 0 }
    ai_catalog_item_consumers.create!(defaults.merge(attributes))
  end

  def create_trigger(consumer)
    ai_flow_triggers.create!(project_id: project.id, ai_catalog_item_consumer_id: consumer.id, description: 'Trigger')
  end

  def create_enabled_flow(item, **attributes)
    enabled_foundational_flows.create!({ catalog_item_id: item.id }.merge(attributes))
  end

  describe '#up' do
    context 'when the readiness score item exists' do
      let!(:readiness_item) { create_flow_item('Readiness Score', 'readiness_score/v1') }
      let!(:readiness_version) { create_version(readiness_item) }
      let!(:readiness_consumer) { create_consumer(readiness_item) }
      let!(:readiness_child_consumer) do
        group_consumer = ai_catalog_item_consumers.create!(ai_catalog_item_id: readiness_item.id,
          group_id: namespace.id, kind: 0)
        create_consumer(readiness_item, parent_item_consumer_id: group_consumer.id, kind: 1)
      end

      let!(:readiness_trigger) { create_trigger(readiness_consumer) }
      let!(:readiness_enabled_flow) { create_enabled_flow(readiness_item, namespace_id: namespace.id) }

      let!(:workplan_item) { create_flow_item('Workplan', 'workplan/v1') }
      let!(:workplan_consumer) { create_consumer(workplan_item) }
      let!(:workplan_trigger) { create_trigger(workplan_consumer) }
      let!(:workplan_enabled_flow) { create_enabled_flow(workplan_item, namespace_id: namespace.id) }

      let!(:workflow) do
        duo_workflows_workflows.create!(
          user_id: user.id, project_id: project.id, ai_catalog_item_id: readiness_item.id,
          ai_catalog_item_version_id: readiness_version.id
        )
      end

      it 'removes the consumers, triggers and enabled foundational flows of the item' do
        migrate!

        expect(ai_catalog_item_consumers.where(ai_catalog_item_id: readiness_item.id)).to be_empty
        expect(ai_flow_triggers.where(id: readiness_trigger.id)).to be_empty
        expect(enabled_foundational_flows.where(catalog_item_id: readiness_item.id)).to be_empty
      end

      it 'soft deletes the item and stops it counting as a foundational flow' do
        migrate!

        readiness_item.reload
        expect(readiness_item.deleted_at).not_to be_nil
        expect(readiness_item.foundational_flow_reference).to be_nil
      end

      it 'keeps the item versions and the Duo workflow session history' do
        migrate!

        expect(ai_catalog_item_versions.where(id: readiness_version.id)).to exist
        expect(workflow.reload).to have_attributes(
          ai_catalog_item_id: readiness_item.id, ai_catalog_item_version_id: readiness_version.id
        )
      end

      it 'leaves other foundational flows, their consumers and triggers untouched' do
        migrate!

        expect(workplan_item.reload).to have_attributes(deleted_at: nil, foundational_flow_reference: 'workplan/v1')
        expect(ai_catalog_item_consumers.where(id: workplan_consumer.id)).to exist
        expect(ai_flow_triggers.where(id: workplan_trigger.id)).to exist
        expect(enabled_foundational_flows.where(id: workplan_enabled_flow.id)).to exist
      end
    end

    context 'when no readiness score item exists' do
      let!(:workplan_item) { create_flow_item('Workplan', 'workplan/v1') }
      let!(:workplan_consumer) { create_consumer(workplan_item) }
      let!(:workplan_trigger) { create_trigger(workplan_consumer) }

      it 'does nothing' do
        expect { migrate! }.not_to change {
          [ai_catalog_items.count, ai_catalog_item_consumers.count, ai_flow_triggers.count,
            workplan_item.reload.updated_at]
        }
      end
    end
  end

  describe '#down' do
    it 'is a no-op' do
      expect { described_class.new.down }.not_to raise_error
    end
  end
end
