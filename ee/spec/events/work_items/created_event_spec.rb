# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::CreatedEvent, :request_store, feature_category: :code_suggestions do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  let(:event) { described_class.build(work_item: work_item, current_user: user) }

  # Custom types are scoped to the root group only on SaaS. Work items are created after this stub
  # so their type resolves through it.
  before do
    stub_saas_features(namespace_scoped_work_item_types: true)
  end

  describe '.build' do
    context 'when the work item has a system-defined type renamed by conversion to a custom type' do
      let_it_be(:custom_type) do
        create(:work_item_custom_type, :converted_from_issue, namespace: group, name: 'Story')
      end

      let(:work_item) { WorkItem.find(create(:work_item, :issue, project: project).id) }

      it 'publishes the new name and keeps the system-defined type id', :aggregate_failures do
        expect(event.event_data[:work_item_type]).to eq('Story')
        expect(event.event_data[:work_item_type_id]).to eq(1)
      end
    end

    context 'when the work item has a custom type' do
      let_it_be(:custom_type) { create(:work_item_custom_type, namespace: group, name: 'Feature request') }
      let(:work_item) { WorkItem.find(create(:work_item, project: project, work_item_type: custom_type).id) }

      it 'publishes the custom type name, not its base type', :aggregate_failures do
        expect(custom_type.base_type).to eq('issue')
        expect(event.event_data[:work_item_type]).to eq('Feature request')
        expect(event.event_data[:work_item_type_id]).to eq(custom_type.id)
      end
    end
  end
end
