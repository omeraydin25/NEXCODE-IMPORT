# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::Skills::AuditEventMessageService, feature_category: :ai_catalog_curation do
  it_behaves_like 'Ai::Catalog::AuditEventMessageService' do
    let_it_be(:item_name, freeze: false) { 'skill' }
    let_it_be(:event_name_prefix, freeze: false) { 'ai_catalog_skill' }
    let_it_be(:schema_version_constant, freeze: false) { Ai::Catalog::ItemVersion::SKILL_SCHEMA_VERSION }
    let_it_be(:project, freeze: false) { create(:project) }
    let_it_be_with_reload(:item) { create(:ai_catalog_skill, :with_released_version, project: project) }

    let(:version) { item.latest_version }
    let(:params) { {} }
    let(:service) { described_class.new(event_type, item, params) }
  end

  describe '#messages' do
    let_it_be(:item) { create(:ai_catalog_skill, :with_released_version) }

    it 'returns no messages for create' do
      expect(described_class.new('create_ai_catalog_skill', item).messages).to eq([])
    end

    it 'returns a generic message for update' do
      skill = Ai::Catalog::Item.find(item.id)

      expect(described_class.new('update_ai_catalog_skill', skill).messages).to eq(['Updated AI skill'])
    end
  end
end
