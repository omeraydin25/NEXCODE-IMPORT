# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::Schema, :aggregate_failures, feature_category: :dap_triggers do
  describe '.validate' do
    using RSpec::Parameterized::TableSyntax

    subject(:result) { described_class.validate(content) }

    context 'with a schema 2 file' do
      let(:content) { "schema: 2\nname: Delivery\nstages: anything\n" }

      it 'accepts it without checking the rest of the file' do
        expect(result).to be_valid
        expect(result.warnings).to be_empty
      end
    end

    context 'when the file declares schema 1 or no schema' do
      where(:content) { ["schema: 1\nname: Delivery\n", "name: Delivery\n"] }

      with_them do
        it 'asks for schema 2' do
          expect(result.errors).to contain_exactly(have_attributes(
            path: 'schema', code: :schema_required,
            message: 'Add `schema: 2` to the file. Other schema versions are not supported.'
          ))
        end
      end
    end

    where(:content, :path, :code) do
      "schema: 3\n"     | 'schema' | :unsupported_schema
      "schema: two\n"   | 'schema' | :invalid_schema
      "schema: 2.5\n"   | 'schema' | :invalid_schema
      "schema: 0\n"     | 'schema' | :invalid_schema
      "schema: [2\n"    | nil      | :invalid_yaml
      "- 2\n"           | nil      | :not_a_mapping
      ""                | nil      | :empty
      nil               | nil      | :empty
    end

    with_them do
      it 'reports one error' do
        expect(result.errors).to contain_exactly(have_attributes(path: path, code: code))
      end
    end

    it 'rejects a file that uses a YAML alias' do
      content = "schema: 2\nname: &n Delivery\ndescription: *n\n"

      expect(described_class.validate(content).errors).to contain_exactly(have_attributes(
        path: nil, code: :aliases, message: 'The file must not use YAML aliases.'
      ))
    end

    it 'accepts a file with an anchor that no alias uses' do
      expect(described_class.validate("schema: 2\nname: &n Delivery\n")).to be_valid
    end

    it 'rejects a file nested too deeply to be read' do
      content = "#{(1..101).map { |depth| "#{' ' * (depth - 1)}key#{depth}:" }.join("\n")} 1"

      expect(described_class.validate(content).errors).to contain_exactly(have_attributes(code: :too_large))
    end

    it 'uses the YAML limit of the item' do
      expect(described_class::MAX_BYTES).to eq(Ai::Catalog::ItemVersion::YAML_DEFINITION_SIZE_LIMIT)
    end

    it 'rejects a file larger than the product reads' do
      content = "schema: 2\nname: #{'a' * described_class::MAX_BYTES}"

      expect(described_class.validate(content).errors).to contain_exactly(have_attributes(code: :too_large))
    end
  end
end
