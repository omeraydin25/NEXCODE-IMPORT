# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer::Format, feature_category: :dependency_management do
  let(:component_data) do
    {
      'type' => 'library',
      'bom-ref' => 'pkg:maven/commons-io/commons-io@2.4',
      'name' => 'commons-io',
      'version' => '2.4',
      'purl' => 'pkg:maven/commons-io/commons-io@2.4'
    }
  end

  subject(:format) { described_class.new }

  describe '#source_files' do
    it 'returns no file' do
      expect(format.source_files(component_data)).to be_empty
    end
  end

  describe '#package_manager' do
    it 'returns no package manager' do
      expect(format.package_manager(component_data)).to be_nil
    end
  end

  describe '#relative_paths' do
    let(:format_class) do
      Class.new(described_class) do
        define_method(:source_files) { |component_data| relative_paths(component_data['paths']) }
      end
    end

    subject(:relative_paths) { format_class.new.source_files('paths' => paths) }

    context 'when a path has a leading slash' do
      let(:paths) { %w[/opt/app/package.json] }

      it 'strips the slash' do
        expect(relative_paths).to eq(%w[opt/app/package.json])
      end
    end

    context 'when a path has no leading slash' do
      let(:paths) { %w[core/pom.xml] }

      it 'keeps the path as it is' do
        expect(relative_paths).to eq(%w[core/pom.xml])
      end
    end

    context 'when a path is blank or only a slash' do
      let(:paths) { ['', ' ', '/', 'core/pom.xml'] }

      it 'leaves the path out' do
        expect(relative_paths).to eq(%w[core/pom.xml])
      end
    end

    context 'when a path is repeated, with or without the leading slash' do
      let(:paths) { %w[/app/b.json app/a.json app/b.json] }

      it 'lists the path once, in the order of its first appearance' do
        expect(relative_paths).to eq(%w[app/b.json app/a.json])
      end
    end

    context 'when there are no paths' do
      let(:paths) { [] }

      it { is_expected.to be_empty }
    end
  end
end
