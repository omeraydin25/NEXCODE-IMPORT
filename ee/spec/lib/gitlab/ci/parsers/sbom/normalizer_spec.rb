# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer, feature_category: :dependency_management do
  let(:default_path) { '3rd Party Input File Path Unknown' }
  let(:data) { { 'components' => components } }

  let(:commons_io) do
    {
      'type' => 'library',
      'bom-ref' => 'pkg:maven/commons-io/commons-io@2.4',
      'name' => 'commons-io',
      'version' => '2.4',
      'purl' => 'pkg:maven/commons-io/commons-io@2.4'
    }
  end

  let(:lodash) do
    {
      'type' => 'library',
      'bom-ref' => 'pkg:npm/lodash@4.17.21',
      'name' => 'lodash',
      'version' => '4.17.21',
      'purl' => 'pkg:npm/lodash@4.17.21'
    }
  end

  let(:components) { [commons_io, lodash] }

  subject(:entries) { described_class.new(data).entries }

  context 'when the SBOM records no source file' do
    it 'gives each component the default location' do
      expect(entries.map { |entry| entry.data['name'] }).to eq(%w[commons-io lodash])
      expect(entries.map(&:path)).to all(eq(default_path))
    end

    it 'keeps the component data as it is' do
      expect(entries.map(&:data)).to eq(components)
    end
  end

  context 'when the SBOM records an install path instead of a manifest' do
    let(:lodash) do
      super().merge('properties' => [{ 'name' => 'cdx:npm:package:path', 'value' => 'node_modules/lodash' }])
    end

    it 'gives each component the default location' do
      expect(entries.map(&:path)).to all(eq(default_path))
    end
  end

  context 'when the SBOM lists an operating system package' do
    let(:operating_system_package) do
      { 'type' => 'library', 'bom-ref' => 'os', 'name' => 'os-package', 'version' => '1.0', 'purl' => purl }
    end

    let(:components) { [operating_system_package, commons_io] }

    where(
      purl: %w[
        pkg:deb/debian/bash@5.2.15-2+b7?distro=debian-12.15
        pkg:apk/alpine/musl@1.2.5-r3?distro=3.20.10
        pkg:rpm/redhat/glibc@2.34-100.el9?distro=redhat-9.4
        pkg:cbl-mariner/mariner/bash@5.1.8-4.cm2
        pkg:wolfi/wolfi/glibc@2.39-r1
      ]
    )

    with_them do
      it 'gives the package one entry with no path' do
        expect(entries.map { |entry| [entry.data['name'], entry.path] })
          .to contain_exactly(['os-package', nil], ['commons-io', default_path])
      end
    end
  end

  context 'when a component has a package URL that cannot be parsed' do
    let(:components) { [commons_io.merge('purl' => 'pkg:nil')] }

    it 'gives it the default location' do
      expect(entries.map(&:path)).to eq([default_path])
    end
  end

  context 'when the SBOM lists a component typed framework' do
    let(:framework) do
      {
        'type' => 'framework',
        'bom-ref' => 'pkg:maven/org.apache.commons/commons-text@1.8',
        'name' => 'commons-text',
        'version' => '1.8',
        'purl' => 'pkg:maven/org.apache.commons/commons-text@1.8'
      }
    end

    let(:file_component) { { 'type' => 'file', 'bom-ref' => 'file-1', 'name' => '/app/a' } }
    let(:components) { [framework, lodash, file_component] }

    it 'reads the framework component as a library and keeps the type of the other components' do
      expect(entries.map(&:data)).to match_array([framework.merge('type' => 'library'), lodash, file_component])
    end

    it 'does not edit the components of the SBOM' do
      expect { entries }.not_to change { data['components'].map { |component| component['type'] } }
    end
  end

  context 'when a component carries Syft locations' do
    let(:lodash) do
      super().merge(
        'properties' => [
          { 'name' => 'syft:location:0:path', 'value' => '/app/package-lock.json' },
          { 'name' => 'syft:location:1:path', 'value' => '/app/package.json' }
        ]
      )
    end

    it 'gives one entry at the first location with the data of the component' do
      lodash_entries = entries.select { |entry| entry.data['name'] == 'lodash' }

      expect(lodash_entries.map(&:path)).to eq(%w[app/package-lock.json])
      expect(lodash_entries.map(&:data)).to contain_exactly(lodash)
    end

    it 'keeps the default location for a component without a location' do
      expect(entries.find { |entry| entry.data['name'] == 'commons-io' }.path).to eq(default_path)
    end
  end

  context 'when an operating system package carries Syft locations' do
    let(:bash) do
      {
        'type' => 'library', 'bom-ref' => 'bash', 'name' => 'bash', 'version' => '5.2.15-2+b7',
        'purl' => 'pkg:deb/debian/bash@5.2.15-2+b7?distro=debian-12.15',
        'properties' => [
          { 'name' => 'syft:location:0:path', 'value' => '/var/lib/dpkg/status' },
          { 'name' => 'syft:location:1:path', 'value' => '/usr/share/doc/bash/copyright' }
        ]
      }
    end

    let(:components) { [bash] }

    it 'gives the package one entry with no path' do
      expect(entries.map { |entry| [entry.data['name'], entry.path] }).to contain_exactly(['bash', nil])
    end
  end

  context 'when a component carries the cdxgen property internal:SrcFile' do
    let(:lodash) do
      super().merge(
        'properties' => [
          { 'name' => 'internal:SrcFile', 'value' => 'foo/package-lock.json' },
          { 'name' => 'internal:SrcFile', 'value' => 'core/package-lock.json' }
        ]
      )
    end

    it 'gives one entry for each file' do
      lodash_entries = entries.select { |entry| entry.data['name'] == 'lodash' }

      expect(lodash_entries.map(&:path)).to eq(%w[foo/package-lock.json core/package-lock.json])
    end

    it 'keeps the default location for a component without the property' do
      expect(entries.find { |entry| entry.data['name'] == 'commons-io' }.path).to eq(default_path)
    end
  end

  context 'when a component carries Syft locations and a cdxgen property' do
    let(:lodash) do
      super().merge(
        'properties' => [
          { 'name' => 'syft:location:0:path', 'value' => '/app/package-lock.json' },
          { 'name' => 'internal:SrcFile', 'value' => 'other/package-lock.json' }
        ]
      )
    end

    it 'reads the Syft locations' do
      expect(entries.select { |entry| entry.data['name'] == 'lodash' }.map(&:path)).to eq(%w[app/package-lock.json])
    end
  end

  context 'when a component carries a blank Syft location and a cdxgen property' do
    let(:lodash) do
      super().merge(
        'properties' => [
          { 'name' => 'syft:location:0:path', 'value' => '' },
          { 'name' => 'internal:SrcFile', 'value' => 'other/package-lock.json' }
        ]
      )
    end

    it 'reads the cdxgen file' do
      expect(entries.select { |entry| entry.data['name'] == 'lodash' }.map(&:path)).to eq(%w[other/package-lock.json])
    end
  end

  context 'when the SBOM has a Trivy manifest component' do
    let(:manifest) do
      {
        'type' => 'application', 'bom-ref' => 'manifest', 'name' => 'core/pom.xml',
        'properties' => [{ 'name' => 'aquasecurity:trivy:Class', 'value' => 'lang-pkgs' }]
      }
    end

    let(:commons_io) { super().merge('bom-ref' => 'io') }
    let(:components) { [manifest, commons_io, lodash] }
    let(:data) { { 'components' => components, 'dependencies' => [{ 'ref' => 'manifest', 'dependsOn' => %w[io] }] } }

    it 'lists a package that the manifest reaches at the manifest' do
      expect(entries.select { |entry| entry.data['name'] == 'commons-io' }.map(&:path)).to eq(%w[core/pom.xml])
    end

    it 'lists the other components at the default location' do
      expect(entries.reject { |entry| entry.data['name'] == 'commons-io' }.map(&:path)).to all(eq(default_path))
    end

    context 'when two manifest components reach the package' do
      let(:other) { manifest.merge('bom-ref' => 'other', 'name' => 'foo/pom.xml') }
      let(:components) { [manifest, other, commons_io] }

      let(:data) do
        {
          'components' => components,
          'dependencies' => [
            { 'ref' => 'manifest', 'dependsOn' => %w[io] },
            { 'ref' => 'other', 'dependsOn' => %w[io] }
          ]
        }
      end

      it 'lists the package at each manifest' do
        expect(entries.select { |entry| entry.data['name'] == 'commons-io' }.map(&:path))
          .to eq(%w[core/pom.xml foo/pom.xml])
      end
    end

    context 'when the manifest component has a blank name' do
      let(:manifest) { super().merge('name' => '') }

      it 'lists the package at the default location' do
        expect(entries.select { |entry| entry.data['name'] == 'commons-io' }.map(&:path)).to eq([default_path])
      end
    end
  end

  context 'when a component carries a Trivy file path' do
    let(:lodash) do
      super().merge(
        'properties' => [{ 'name' => 'aquasecurity:trivy:FilePath', 'value' => 'opt/app/package.json' }]
      )
    end

    it 'gives the file path as the path' do
      expect(entries.find { |entry| entry.data['name'] == 'lodash' }.path).to eq('opt/app/package.json')
    end

    it 'keeps the default location for a component without a file path' do
      expect(entries.find { |entry| entry.data['name'] == 'commons-io' }.path).to eq(default_path)
    end

    context 'when the component is an operating system package' do
      let(:lodash) do
        super().merge('purl' => 'pkg:apk/alpine/musl@1.2.5-r3?distro=3.20.10', 'name' => 'musl')
      end

      it 'gives the package no path' do
        expect(entries.find { |entry| entry.data['name'] == 'musl' }.path).to be_nil
      end
    end

    context 'when a manifest component also reaches the package' do
      let(:lodash) { super().merge('bom-ref' => 'lodash') }

      let(:manifest) do
        {
          'type' => 'application', 'bom-ref' => 'manifest', 'name' => 'pom.xml',
          'properties' => [{ 'name' => 'aquasecurity:trivy:Class', 'value' => 'lang-pkgs' }]
        }
      end

      let(:components) { [manifest, lodash] }
      let(:dependencies) { [{ 'ref' => 'manifest', 'dependsOn' => %w[lodash] }] }
      let(:data) { { 'components' => components, 'dependencies' => dependencies } }

      it 'reads the file path before the manifest' do
        expect(entries.find { |entry| entry.data['name'] == 'lodash' }.path).to eq('opt/app/package.json')
      end
    end
  end

  context 'when a component carries a cdxgen property and a Trivy file path' do
    let(:lodash) do
      super().merge(
        'properties' => [
          { 'name' => 'internal:SrcFile', 'value' => 'other/package-lock.json' },
          { 'name' => 'aquasecurity:trivy:FilePath', 'value' => 'opt/app/package.json' }
        ]
      )
    end

    it 'reads the cdxgen property' do
      expect(entries.find { |entry| entry.data['name'] == 'lodash' }.path).to eq('other/package-lock.json')
    end
  end

  context 'when a component carries a Trivy package type' do
    let(:lodash) do
      super().merge(
        'properties' => [
          { 'name' => 'aquasecurity:trivy:PkgType', 'value' => 'node-pkg' },
          { 'name' => 'internal:SrcFile', 'value' => 'app/package.json' },
          { 'name' => 'internal:SrcFile', 'value' => 'app/package-lock.json' }
        ]
      )
    end

    it 'gives the package manager that the type maps to to each entry of the component' do
      expect(entries.select { |entry| entry.data['name'] == 'lodash' }.map(&:recorded_package_manager))
        .to eq(%w[npm npm])
    end

    it 'gives no package manager to a component without a package type' do
      expect(entries.find { |entry| entry.data['name'] == 'commons-io' }.recorded_package_manager).to be_nil
    end

    context 'when the component is an operating system package' do
      let(:lodash) do
        super().merge('purl' => 'pkg:deb/debian/lodash@4.17.21', 'properties' => [
          { 'name' => 'aquasecurity:trivy:PkgType', 'value' => 'debian' }
        ])
      end

      it 'gives the package no package manager' do
        expect(entries.find { |entry| entry.data['name'] == 'lodash' }.recorded_package_manager).to be_nil
      end
    end
  end

  context 'when the SBOM lists a package twice' do
    let(:components) { [lodash, lodash] }

    it 'gives an entry for each listing' do
      expect(entries.map { |entry| entry.data['name'] }).to eq(%w[lodash lodash])
    end
  end

  context 'when the SBOM has an empty list of components' do
    let(:data) { { 'components' => [] } }

    it { is_expected.to be_empty }
  end

  context 'when the SBOM has no components' do
    let(:data) { {} }

    it { is_expected.to be_empty }
  end

  describe '.default_path?' do
    subject { described_class.default_path?(path) }

    context 'with the default path' do
      let(:path) { default_path }

      it { is_expected.to be(true) }
    end

    context 'with another path' do
      where(
        path: [
          'core/pom.xml',
          '3rd Party Input File Path Unknown/pom.xml',
          'core/3rd Party Input File Path Unknown',
          '3rd party input file path unknown',
          '',
          nil
        ]
      )

      with_them do
        it { is_expected.to be(false) }
      end
    end
  end
end
