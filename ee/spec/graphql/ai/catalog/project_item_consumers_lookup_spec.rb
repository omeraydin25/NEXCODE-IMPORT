# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::ProjectItemConsumersLookup, feature_category: :ai_catalog_curation do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:project) { create(:project, group: subgroup) }
  let_it_be(:other_project) { create(:project, group: group) }
  let_it_be(:personal_project) { create(:project) }
  let_it_be(:item) { create(:ai_catalog_flow, :public) }
  let_it_be(:other_item) { create(:ai_catalog_flow, :public) }

  let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group, item: item) }
  let_it_be(:project_consumer) { create(:ai_catalog_item_consumer, project: other_project, item: item) }

  let(:pairs) { [[project, item.id], [other_project, item.id], [personal_project, item.id], [project, other_item.id]] }
  let(:include_inherited) { true }

  subject(:consumers) { described_class.new(pairs, include_inherited: include_inherited).execute }

  it 'returns the project configuration, or else the inherited one, for each pair that has one' do
    expect(consumers).to eq(
      [project, item.id] => inheritance_consumer,
      [other_project, item.id] => project_consumer
    )
  end

  it 'sets the preloaded top-level group on inherited configurations' do
    expect(consumers[[project, item.id]].association(:group)).to be_loaded
    expect(consumers[[project, item.id]].group).to eq(group)
  end

  context 'when there are no pairs' do
    let(:pairs) { [] }

    it 'returns no configurations without a query' do
      expect { expect(consumers).to eq({}) }.not_to exceed_query_limit(0)
    end
  end

  context 'when include_inherited is false' do
    let(:include_inherited) { false }

    it 'returns only project configurations' do
      expect(consumers).to eq([other_project, item.id] => project_consumer)
    end
  end

  context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
    before do
      stub_feature_flags(ai_catalog_group_inherited_consumers: false)
    end

    it 'returns only project configurations' do
      expect(consumers).to eq([other_project, item.id] => project_consumer)
    end
  end

  context 'when the top-level group has a non-inheritance configuration' do
    let_it_be(:group_item) { create(:ai_catalog_flow, :public) }
    let(:pairs) { [[project, group_item.id]] }

    before do
      create(:ai_catalog_item_consumer, group: group, item: group_item)
    end

    it { is_expected.to be_empty }
  end
end
