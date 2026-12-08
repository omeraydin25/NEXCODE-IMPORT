# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer::Syft, feature_category: :dependency_management do
  let(:properties) do
    [
      { 'name' => 'syft:package:type', 'value' => 'npm' },
      { 'name' => 'syft:location:0:path', 'value' => '/app/package-lock.json' },
      { 'name' => 'syft:location:1:path', 'value' => '/app/package.json' },
      { 'name' => 'syft:metadata:-:path', 'value' => '/not/a/location' }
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

    it 'returns the first location without the leading slash' do
      expect(source_files).to eq(%w[app/package-lock.json])
    end

    context 'when location 0 is listed after another location' do
      let(:properties) do
        [
          { 'name' => 'syft:location:1:path', 'value' => '/app/package.json' },
          { 'name' => 'syft:location:0:path', 'value' => '/app/package-lock.json' }
        ]
      end

      it 'returns location 0' do
        expect(source_files).to eq(%w[app/package-lock.json])
      end
    end

    context 'when the package has no location 0' do
      let(:properties) { [{ 'name' => 'syft:location:1:path', 'value' => '/app/package.json' }] }

      it { is_expected.to be_empty }
    end

    context 'when a path has no leading slash' do
      let(:properties) { [{ 'name' => 'syft:location:0:path', 'value' => 'core/pom.xml' }] }

      it 'returns it as it is' do
        expect(source_files).to eq(%w[core/pom.xml])
      end
    end

    context 'when the index of a location is not a number' do
      let(:properties) { [{ 'name' => 'syft:location:primary:path', 'value' => '/app/package.json' }] }

      it { is_expected.to be_empty }
    end

    context 'when the name of a property only contains the name of a location' do
      let(:properties) do
        [
          { 'name' => 'other:syft:location:0:path', 'value' => '/app/package.json' },
          { 'name' => 'syft:location:0:path:extra', 'value' => '/app/package-lock.json' }
        ]
      end

      it { is_expected.to be_empty }
    end

    context 'when location 0 has no value' do
      let(:properties) { [{ 'name' => 'syft:location:0:path' }] }

      it { is_expected.to be_empty }
    end

    context 'when location 0 has an empty value' do
      let(:properties) { [{ 'name' => 'syft:location:0:path', 'value' => '' }] }

      it { is_expected.to be_empty }
    end

    context 'when location 0 is only a slash' do
      let(:properties) { [{ 'name' => 'syft:location:0:path', 'value' => '/' }] }

      it { is_expected.to be_empty }
    end

    context 'when the component has no properties' do
      let(:component_data) { super().except('properties') }

      it { is_expected.to be_empty }
    end
  end
end
