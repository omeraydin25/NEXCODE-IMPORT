# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe ComplianceManagement::ComplianceFramework::Controls::SchemaGenerator, feature_category: :compliance_management do
  let(:registry) { ComplianceManagement::ComplianceFramework::Controls::Registry }

  describe '.generate' do
    let(:schema) { described_class.generate }

    it 'generates a valid JSON schema' do
      expect(schema['$schema']).to eq('http://json-schema.org/draft-07/schema#')
      expect(schema['title']).to eq('Compliance Requirements Control Expression Schema')
      expect(schema['type']).to eq('object')
      expect(schema['properties']).to be_present
      expect(schema['required']).to eq(%w[field operator value])
      expect(schema['additionalProperties']).to be(false)
    end

    it 'includes all control fields in the schema enum' do
      expect(schema['properties']['field']['enum']).to include(*registry.schema_fields)
    end

    it 'includes all valid operators in the schema' do
      all_operators = registry::CONTROL_TYPES.values.flat_map { |t| t[:valid_operators] }.uniq

      expect(schema['properties']['operator']['enum']).to match_array(all_operators)
    end

    it 'creates type-specific validation conditions for boolean fields' do
      boolean_fields = registry.schema_field_types[:boolean]&.map { |c| (c[:field_id] || c[:id]).to_s } || []

      boolean_condition = schema['allOf'].find do |condition|
        condition.dig('if', 'properties', 'field', 'enum')&.sort == boolean_fields.sort
      end

      expect(boolean_condition).to be_present
      expect(boolean_condition.dig('then', 'properties', 'value', 'type')).to eq('boolean')
      expect(boolean_condition.dig('then', 'properties', 'operator', 'enum'))
        .to eq(registry::CONTROL_TYPES[:boolean][:valid_operators])
    end

    it 'creates type-specific validation conditions for string fields' do
      string_fields = registry.schema_field_types[:string]&.map { |c| (c[:field_id] || c[:id]).to_s } || []

      string_condition = schema['allOf'].find do |condition|
        condition.dig('if', 'properties', 'field', 'enum')&.sort == string_fields.sort
      end

      expect(string_fields).to include('default_branch_name')
      expect(string_condition).to be_present
      expect(string_condition.dig('then', 'properties', 'value')).to include(
        'type' => 'string',
        'format' => 'git-branch-name'
      )
      expect(string_condition.dig('then', 'properties', 'operator', 'enum'))
        .to eq(registry::CONTROL_TYPES[:string][:valid_operators])
    end

    context 'when the registry has no string fields' do
      before do
        allow(registry).to receive(:controls).and_return(registry.controls.slice(:default_branch_protected))
      end

      it 'generates only the boolean constraint' do
        value_types = schema['allOf'].map { |condition| condition.dig('then', 'properties', 'value', 'type') }

        expect(value_types).to eq(['boolean'])
      end
    end

    context 'when a string control has no separate field ID' do
      before do
        control = registry.controls.fetch(:default_branch_name_matches).except(:field_id)

        allow(registry).to receive(:controls).and_return(default_branch_name_matches: control)
      end

      it 'uses the control ID in the string constraint' do
        string_condition = schema['allOf'].sole

        expect(string_condition.dig('if', 'properties', 'field', 'enum')).to eq(['default_branch_name_matches'])
      end
    end

    context 'when a string control has no format' do
      before do
        control = registry.controls.fetch(:default_branch_name_matches).except(:value_format)

        allow(registry).to receive(:controls).and_return(default_branch_name_matches: control)
      end

      it 'validates the value as a string' do
        value_schema = schema['allOf'].sole.dig('then', 'properties', 'value')

        expect(value_schema).to eq('type' => 'string')
      end
    end

    it 'creates type-specific validation conditions for numeric fields' do
      numeric_fields = registry.schema_field_types[:number]&.map { |c| (c[:field_id] || c[:id]).to_s } || []

      numeric_condition = schema['allOf'].find do |condition|
        condition.dig('if', 'properties', 'field', 'enum')&.sort == numeric_fields.sort
      end

      expect(numeric_condition).to be_present
      expect(numeric_condition.dig('then', 'properties', 'value', 'type')).to eq('number')
      expect(numeric_condition.dig('then', 'properties', 'operator', 'enum'))
        .to eq(registry::CONTROL_TYPES[:numeric][:valid_operators])
    end
  end
end
