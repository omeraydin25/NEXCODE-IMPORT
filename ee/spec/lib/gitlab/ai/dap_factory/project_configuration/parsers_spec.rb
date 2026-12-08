# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::ProjectConfiguration::Parsers, :aggregate_failures,
  feature_category: :dap_triggers do
  let(:v2_parser) { Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser }

  describe '.parse' do
    it 'returns the schema errors for a file without a schema' do
      result = described_class.parse("name: Factory\n")

      expect(result).not_to be_valid
      expect(result.configuration).to be_nil
    end

    it 'reads a schema 2 file' do
      content = "schema: 2\nname: Factory\nstages:\n  build:\n    enabled: true\n"

      result = described_class.parse(content)

      expect(result).to be_valid
      expect(result.configuration).to have_attributes(schema: 2, name: 'Factory', yaml: content)
      expect(result.configuration.stage('build')).to be_enabled
    end
  end

  describe '.for_schema' do
    it 'returns the parser for the schema' do
      expect(described_class.for_schema(2)).to eq(v2_parser)
    end

    it 'raises for an unknown schema' do
      expect { described_class.for_schema(99) }.to raise_error(ArgumentError, 'no parser for schema 99')
    end
  end

  describe '.load' do
    let(:configuration) { described_class.parse("schema: 2\nname: Factory\n").configuration }

    it 'loads a stored definition' do
      item_version = Ai::Catalog::ItemVersion.new(schema_version: v2_parser::ITEM_SCHEMA_VERSION,
        definition: v2_parser.dump(configuration))

      expect(described_class.load(item_version)).to eq(configuration)
    end

    it 'returns nil for an unknown schema version' do
      item_version = Ai::Catalog::ItemVersion.new(schema_version: 99, definition: {})

      expect(described_class.load(item_version)).to be_nil
    end
  end
end
