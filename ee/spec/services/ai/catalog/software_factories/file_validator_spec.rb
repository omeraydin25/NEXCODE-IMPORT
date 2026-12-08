# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::SoftwareFactories::FileValidator, :aggregate_failures, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project) }

  subject(:result) { described_class.new(project: project, content: content).validate }

  context 'with a valid file' do
    let(:content) { "schema: 2\nname: Delivery\nvisibility: restricted\n" }

    it 'returns the configuration checked against the current definition' do
      expect(result).to be_valid
      expect(result.configuration).to have_attributes(name: 'Delivery',
        definition_version: Gitlab::Ai::DapFactory::Definition.current.version)
    end

    it 'saves nothing' do
      expect { result }.not_to change { Ai::Catalog::Item.count }
    end

    it 'builds the item from the checked configuration' do
      validator = described_class.new(project: project, content: content)

      expect(validator.validate).to be_valid
      expect(validator.item.latest_version.definition).to include('name' => 'Delivery',
        'system' => { 'definition_version' => Gitlab::Ai::DapFactory::Definition.current.version })
    end

    it 'checks a new factory against the current definition' do
      expect(Gitlab::Ai::DapFactory::ProjectConfiguration::DefinitionChecker)
        .to receive(:definition_for).with(nil).and_call_original

      result
    end
  end

  context 'when the schema is not valid' do
    let(:content) { "name: Delivery\n" }

    it 'reports the schema error without building the item' do
      expect(Ai::Catalog::SoftwareFactories::ItemBuilder).not_to receive(:new)

      expect(result.errors).to contain_exactly(have_attributes(code: :schema_required))
    end

    it 'has no item' do
      expect(described_class.new(project: project, content: content).item).to be_nil
    end
  end

  context 'when the file breaks the rules of the factory definition' do
    let(:content) { "schema: 2\nname: Delivery\nstages: { verify: { enabled: true } }\n" }

    it 'reports the errors without building the item' do
      expect(Ai::Catalog::SoftwareFactories::ItemBuilder).not_to receive(:new)

      expect(result.errors.map(&:code)).to include(:missing_status, :manual_required)
      expect(result.configuration).to be_nil
    end
  end

  context 'with project rules' do
    let_it_be(:project) { create(:project, :in_group) }

    let(:content) do
      "schema: 2\nname: Delivery\nstatus: { verify: Shipped, build: Done }\n" \
        "stages: { verify: { enabled: true }, build: { enabled: true, checkpoint: true } }\n"
    end

    it 'reports the definition and project errors together' do
      expect(result.configuration).to be_nil
      expect(result.errors.map(&:code)).to contain_exactly(:manual_required, :unknown_status)
    end

    it 'skips the project errors when asked' do
      result = described_class.new(project: project, content: content, check_project: false).validate

      expect(result.errors.map(&:code)).to contain_exactly(:manual_required)
    end

    it 'keeps the project warnings on a valid file' do
      stub_feature_flags(ai_flow_trigger_chaining: false)
      content = "schema: 2\nname: Delivery\nstatus: { build: In progress, review: Done }\n" \
        "stages: { build: { enabled: true }, review: { enabled: true } }\n"

      result = described_class.new(project: project, content: content).validate

      expect(result).to be_valid
      expect(result.warnings.map(&:code)).to include(:chaining_off)
    end
  end

  context 'with keys the file does not know' do
    let(:content) { "schema: 2\nname: Delivery\nowner: me\n" }

    it 'is valid and keeps the warnings' do
      expect(result).to be_valid
      expect(result.warnings).to contain_exactly(have_attributes(path: 'owner', code: :unknown_key))
    end
  end

  context 'when the item model refuses the values' do
    let(:content) { "schema: 2\nname: ab\nvisibility: public\n" }

    it 'reports the model errors at the file keys' do
      expect(result.configuration).to be_nil
      expect(result.errors).to contain_exactly(
        have_attributes(path: 'name', code: :invalid_item, message: a_string_including('Name')),
        have_attributes(path: 'visibility', code: :invalid_item,
          message: 'Visibility must be private or restricted for a Software Factory')
      )
    end
  end

  context 'when the stored definition is larger than the item allows' do
    # At the file limit, but each quote is escaped in the stored JSON, so the definition is over its limit.
    let(:header) { "schema: 2\nname: Delivery\n# " }
    let(:content) { header + ('"' * (Gitlab::Ai::DapFactory::Schema::MAX_BYTES - header.bytesize)) }

    it 'reports the size once' do
      expect(content.bytesize).to be <= Gitlab::Ai::DapFactory::Schema::MAX_BYTES
      expect(result.errors).to contain_exactly(have_attributes(path: nil, code: :invalid_item,
        message: a_string_including('too large')))
    end
  end

  context 'when the project has a factory' do
    let_it_be(:item) do
      create(:ai_catalog_software_factory, :restricted, project: project,
        versions: build_list(:ai_catalog_software_factory_version, 1, :released, item: nil, version: '1.0.0',
          definition: { 'schema' => 2, 'name' => 'Delivery', 'visibility' => 'restricted', 'stages' => {},
                        'system' => { 'definition_version' => 1 },
                        'yaml_definition' => "schema: 2\nname: Delivery\nvisibility: restricted\n" }))
    end

    let(:content) { "schema: 2\nname: Delivery\nvisibility: private\n" }

    before do
      # Saved without validation: only the consumer's existence matters here, not how it was enabled.
      build(:ai_catalog_item_consumer, project: create(:project), item: item).save!(validate: false)
    end

    it 'checks the change against it, without changing it' do
      expect(result.errors).to contain_exactly(have_attributes(path: 'visibility', code: :invalid_item))
      expect(item.reload).to be_visibility_restricted
    end

    it 'checks the file against the definition version the factory was published with' do
      expect(Gitlab::Ai::DapFactory::ProjectConfiguration::DefinitionChecker)
        .to receive(:definition_for).with(1).and_call_original

      result
    end
  end
end
