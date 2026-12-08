# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer::Properties, feature_category: :dependency_management do
  describe '.values' do
    let(:properties) do
      [
        { 'name' => 'syft:package:type', 'value' => 'npm' },
        { 'name' => 'syft:location:0:path', 'value' => '/app/package.json' },
        { 'name' => 'syft:location:1:path' },
        { 'name' => 'syft:location:2:path', 'value' => '/app/package-lock.json' },
        { 'value' => 'no name' }
      ]
    end

    let(:component_data) { { 'name' => 'lodash', 'properties' => properties } }

    subject(:values) { described_class.values(component_data) { |name| name.start_with?('syft:location') } }

    it 'returns the values of the properties whose name is accepted, in the order of the component' do
      expect(values).to eq(%w[/app/package.json /app/package-lock.json])
    end

    it 'passes an empty name to the block for a property without a name' do
      expect(described_class.values(component_data, &:empty?)).to eq(['no name'])
    end

    context 'when the component has no properties' do
      let(:component_data) { { 'name' => 'lodash' } }

      it { is_expected.to be_empty }
    end

    context 'when the properties are null' do
      let(:component_data) { { 'name' => 'lodash', 'properties' => nil } }

      it { is_expected.to be_empty }
    end
  end
end
