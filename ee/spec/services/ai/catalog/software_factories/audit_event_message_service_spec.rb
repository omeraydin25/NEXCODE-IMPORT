# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::SoftwareFactories::AuditEventMessageService, feature_category: :dap_triggers do
  it_behaves_like 'Ai::Catalog::AuditEventMessageService' do
    let_it_be(:item_name, freeze: false) { 'Software Factory' }
    let_it_be(:event_name_prefix, freeze: false) { 'ai_catalog_software_factory' }
    let_it_be(:schema_version_constant, freeze: false) do
      Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser::ITEM_SCHEMA_VERSION
    end

    let_it_be(:project, freeze: false) { create(:project) }
    let_it_be_with_reload(:item) { create(:ai_catalog_software_factory, :with_released_version, project: project) }

    let(:version) { item.latest_version }
    let(:params) { {} }
    let(:service) { described_class.new(event_type, item, params) }
  end

  it 'reads items stored at the schema version of the Software Factory parser' do
    item = create(:ai_catalog_software_factory, :with_released_version)
    allow(item.latest_version).to receive(:schema_version)
      .and_return(Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser::ITEM_SCHEMA_VERSION)

    expect { described_class.new('create_ai_catalog_software_factory', item).messages }.not_to raise_error
  end

  describe '#messages' do
    let_it_be(:item) { create(:ai_catalog_software_factory, :with_released_version, visibility: :restricted) }

    let(:params) { {} }
    let(:released_version_message) { "Released version #{item.latest_version.version} of AI Software Factory" }

    subject(:messages) { described_class.new(event_type, item, params).messages }

    context 'when the factory is published for the first time' do
      let(:event_type) { 'create_ai_catalog_software_factory' }

      it 'describes the factory and its released version' do
        expect(messages).to eq(['Created a new restricted AI Software Factory', released_version_message])
      end
    end

    context 'when a new version is published' do
      let(:event_type) { 'update_ai_catalog_software_factory' }

      it 'describes the released version when no catalog field changed' do
        expect(messages).to eq([released_version_message])
      end

      context 'when catalog fields changed' do
        let(:params) do
          { changes: { 'name' => %w[Old New], 'description' => %w[Old New], 'visibility' => %w[private restricted] } }
        end

        it 'describes each change and the released version' do
          expect(messages).to eq([
            'Updated AI Software Factory: Changed name, Changed description',
            'Made AI Software Factory restricted',
            released_version_message
          ])
        end
      end
    end
  end
end
