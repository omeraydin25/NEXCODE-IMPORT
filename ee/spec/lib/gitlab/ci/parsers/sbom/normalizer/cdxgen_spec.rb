# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer::Cdxgen, feature_category: :dependency_management do
  let(:properties) do
    [
      { 'name' => 'internal:SrcFile', 'value' => 'foo/package-lock.json' },
      { 'name' => 'internal:SrcFile', 'value' => 'core/package-lock.json' }
    ]
  end

  let(:component_data) do
    {
      'type' => 'library',
      'bom-ref' => 'pkg:npm/lodash@4.17.21',
      'name' => 'lodash',
      'version' => '4.17.21',
      'purl' => 'pkg:npm/lodash@4.17.21',
      'properties' => properties
    }
  end

  subject(:format) { described_class.new }

  describe '#source_files' do
    subject(:source_files) { format.source_files(component_data) }

    it 'returns each file of the component in order' do
      expect(source_files).to eq(%w[foo/package-lock.json core/package-lock.json])
    end

    %w[internal:SrcFile SrcFile].each do |property_name|
      context "when the component carries the property #{property_name}" do
        let(:properties) do
          [
            { 'name' => property_name, 'value' => 'foo/package-lock.json' },
            { 'name' => property_name, 'value' => 'core/package-lock.json' },
            { 'name' => property_name, 'value' => 'core/package-lock.json' }
          ]
        end

        it 'returns each file once, in the order of the component' do
          expect(source_files).to eq(%w[foo/package-lock.json core/package-lock.json])
        end
      end
    end

    context 'when the component carries absolute source files' do
      let(:properties) do
        [
          { 'name' => 'internal:SrcFile', 'value' => '/usr/local/lib/node_modules/npm/package.json' },
          { 'name' => 'internal:SrcFile', 'value' => 'usr/local/lib/node_modules/npm/package.json' },
          { 'name' => 'internal:SrcFile', 'value' => '/' },
          { 'name' => 'internal:SrcFile', 'value' => '/core/package-lock.json' }
        ]
      end

      it 'returns each file without the leading slash and once' do
        expect(source_files).to eq(%w[usr/local/lib/node_modules/npm/package.json core/package-lock.json])
      end
    end

    context 'when the component carries properties that are not source files' do
      let(:properties) do
        [
          { 'name' => 'internal:SrcFile', 'value' => '' },
          { 'name' => 'SrcFile' },
          { 'name' => 'other:SrcFile', 'value' => 'foo/package-lock.json' },
          { 'name' => 'internal:SrcFile:extra', 'value' => 'foo/package-lock.json' },
          { 'name' => 'internal:ImportedModules', 'value' => 'lodash' }
        ]
      end

      it { is_expected.to be_empty }
    end

    context 'when the component has no properties' do
      let(:component_data) { super().except('properties') }

      it { is_expected.to be_empty }
    end
  end
end
