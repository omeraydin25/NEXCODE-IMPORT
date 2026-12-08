# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer::Trivy, feature_category: :dependency_management do
  let(:manifest_properties) do
    [
      { 'name' => 'aquasecurity:trivy:Class', 'value' => 'lang-pkgs' },
      { 'name' => 'aquasecurity:trivy:Type', 'value' => 'pom' }
    ]
  end

  let(:manifest) do
    { 'type' => 'application', 'bom-ref' => 'core', 'name' => 'core/pom.xml', 'properties' => manifest_properties }
  end

  let(:core_manifest) { manifest }
  let(:foo_manifest) { manifest.merge('bom-ref' => 'foo', 'name' => 'foo/pom.xml') }

  let(:commons_io) do
    {
      'type' => 'library', 'bom-ref' => 'io', 'name' => 'commons-io', 'version' => '2.4',
      'purl' => 'pkg:maven/commons-io/commons-io@2.4'
    }
  end

  let(:commons_lang) do
    {
      'type' => 'library', 'bom-ref' => 'lang', 'name' => 'commons-lang3', 'version' => '3.9',
      'purl' => 'pkg:maven/org.apache.commons/commons-lang3@3.9'
    }
  end

  let(:lodash) do
    {
      'type' => 'library', 'bom-ref' => 'lodash', 'name' => 'lodash', 'version' => '4.17.21',
      'purl' => 'pkg:npm/lodash@4.17.21'
    }
  end

  let(:components) { [core_manifest, foo_manifest, commons_io, lodash, commons_lang] }

  let(:dependencies) do
    [
      { 'ref' => 'core', 'dependsOn' => %w[io lodash] },
      { 'ref' => 'foo', 'dependsOn' => %w[io] },
      { 'ref' => 'io', 'dependsOn' => %w[lang] },
      { 'ref' => 'lang', 'dependsOn' => %w[io] },
      { 'ref' => 'lodash', 'dependsOn' => [] }
    ]
  end

  let(:data) { { 'components' => components, 'dependencies' => dependencies } }

  subject(:format) { described_class.new(data) }

  describe '#source_files' do
    it 'returns the name of each manifest that reaches the package' do
      expect(format.source_files(commons_io)).to eq(%w[core/pom.xml foo/pom.xml])
    end

    it 'returns the name of each manifest that reaches the package through another package' do
      expect(format.source_files(commons_lang)).to eq(%w[core/pom.xml foo/pom.xml])
    end

    it 'returns one manifest when only one reaches the package' do
      expect(format.source_files(lodash)).to eq(%w[core/pom.xml])
    end

    it 'returns no file for a manifest component' do
      expect(format.source_files(core_manifest)).to be_empty
    end

    it 'does not edit the SBOM' do
      expect { format.source_files(commons_io) }.not_to change { data.to_json }
    end

    context 'when two manifest components have the same name' do
      let(:foo_manifest) { manifest.merge('bom-ref' => 'second') }
      let(:components) { [core_manifest, foo_manifest, commons_io] }

      let(:dependencies) do
        [{ 'ref' => 'core', 'dependsOn' => %w[io] }, { 'ref' => 'second', 'dependsOn' => %w[io] }]
      end

      it 'returns the name once' do
        expect(format.source_files(commons_io)).to eq(%w[core/pom.xml])
      end
    end

    context 'when no manifest reaches the package' do
      let(:dependencies) { [{ 'ref' => 'foo', 'dependsOn' => %w[io] }] }

      it 'returns no file' do
        expect(format.source_files(lodash)).to be_empty
      end
    end

    context 'when the SBOM has no dependencies' do
      let(:data) { { 'components' => components } }

      it 'returns no file' do
        expect(format.source_files(commons_io)).to be_empty
      end
    end

    context 'when the SBOM has no components' do
      let(:data) { {} }

      it 'returns no file' do
        expect(format.source_files(commons_io)).to be_empty
      end
    end

    context 'when the package has no bom-ref' do
      it 'returns no file' do
        expect(format.source_files(commons_io.except('bom-ref'))).to be_empty
      end
    end

    context 'when a dependency refers to a ref that is not a component' do
      let(:dependencies) { [{ 'ref' => 'core', 'dependsOn' => %w[io missing] }] }

      it 'returns the manifest of the packages that exist' do
        expect(format.source_files(commons_io)).to eq(%w[core/pom.xml])
      end
    end

    context 'when the component with the manifest class is typed library' do
      let(:core_manifest) { super().merge('type' => 'library') }

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to eq(%w[foo/pom.xml])
      end
    end

    context 'when the component with the manifest class has a package URL' do
      let(:core_manifest) { super().merge('purl' => 'pkg:maven/g/core@1.0') }

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to eq(%w[foo/pom.xml])
      end
    end

    context 'when the component with the manifest class has no bom-ref' do
      let(:core_manifest) { super().except('bom-ref') }

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to eq(%w[foo/pom.xml])
      end
    end

    context 'when the component with the manifest class has a blank name' do
      let(:core_manifest) { super().merge('name' => '') }

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to eq(%w[foo/pom.xml])
      end
    end

    context 'when the component with the manifest class has no name' do
      let(:core_manifest) { super().except('name') }

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to eq(%w[foo/pom.xml])
      end
    end

    context 'when an application without a package URL has the operating system class' do
      let(:core_manifest) do
        super().merge('properties' => [{ 'name' => 'aquasecurity:trivy:Class', 'value' => 'os-pkgs' }])
      end

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to eq(%w[foo/pom.xml])
      end
    end

    context 'when the component is the operating system component of an image scan' do
      let(:operating_system) do
        {
          'type' => 'operating-system', 'bom-ref' => 'os', 'name' => 'alpine',
          'properties' => [{ 'name' => 'aquasecurity:trivy:Class', 'value' => 'os-pkgs' }]
        }
      end

      let(:components) { [operating_system, commons_io] }
      let(:dependencies) { [{ 'ref' => 'os', 'dependsOn' => %w[io] }] }

      it 'does not read it as a manifest' do
        expect(format.source_files(commons_io)).to be_empty
      end
    end

    context 'when the package has a Trivy file path' do
      let(:file_path) { 'opt/app/node_modules/lodash/package.json' }

      let(:lodash) do
        super().merge(
          'properties' => [
            { 'name' => 'aquasecurity:trivy:PkgType', 'value' => 'node-pkg' },
            { 'name' => 'aquasecurity:trivy:FilePath', 'value' => file_path }
          ]
        )
      end

      it 'returns the file path as it is written' do
        expect(format.source_files(lodash)).to eq(%w[opt/app/node_modules/lodash/package.json])
      end

      context 'when the file path has a leading slash' do
        let(:file_path) { '/opt/app/package.json' }

        it 'strips the slash' do
          expect(format.source_files(lodash)).to eq(%w[opt/app/package.json])
        end
      end

      context 'when the file path appears twice' do
        let(:lodash) do
          super().merge(
            'properties' => [
              { 'name' => 'aquasecurity:trivy:FilePath', 'value' => file_path },
              { 'name' => 'aquasecurity:trivy:FilePath', 'value' => file_path }
            ]
          )
        end

        it 'returns it once' do
          expect(format.source_files(lodash)).to eq([file_path])
        end
      end

      context 'when the file path has no value' do
        let(:file_path) { '' }

        it 'returns the manifests that reach the package' do
          expect(format.source_files(lodash)).to eq(%w[core/pom.xml])
        end
      end
    end
  end

  describe '#package_manager' do
    let(:pkg_type) { 'pom' }

    let(:component_data) do
      commons_io.merge('properties' => [{ 'name' => 'aquasecurity:trivy:PkgType', 'value' => pkg_type }])
    end

    subject(:package_manager) { format.package_manager(component_data) }

    it 'returns the package manager that the package type maps to' do
      expect(package_manager).to eq('maven')
    end

    context 'when the package type is an operating system type' do
      let(:pkg_type) { 'debian' }

      it { is_expected.to eq('apt') }
    end

    context 'when the package type has no package manager in the map' do
      let(:pkg_type) { 'unmapped' }

      it { is_expected.to be_nil }
    end

    context 'when the component records two package types' do
      let(:component_data) do
        commons_io.merge(
          'properties' => [
            { 'name' => 'aquasecurity:trivy:PkgType', 'value' => 'pom' },
            { 'name' => 'aquasecurity:trivy:PkgType', 'value' => 'debian' }
          ]
        )
      end

      it 'reads the first' do
        expect(package_manager).to eq('maven')
      end
    end

    context 'when the component records no package type' do
      let(:component_data) { commons_io }

      it { is_expected.to be_nil }
    end
  end
end
