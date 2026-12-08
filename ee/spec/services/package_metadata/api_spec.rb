# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::API, feature_category: :software_composition_analysis do
  describe '.package_versions' do
    let_it_be(:published_at) { Time.zone.parse('2024-06-01 12:00:00 UTC') }

    before_all do
      create(:pm_published_version, purl_type: :npm, name: 'lodash', version: '4.17.21', published_at: published_at)
      create(:pm_published_version, purl_type: :pypi, name: 'requests', version: '2.32.3', published_at: published_at)
      create(:pm_published_version, purl_type: :npm, name: 'react', version: '18.3.1', published_at: nil)
      %i[npm pypi].each { |purl_type| create_checkpoint(purl_type) }
    end

    def create_checkpoint(purl_type, **attributes)
      create(:pm_checkpoint, purl_type: purl_type, data_type: :package_versions, version_format: :v3, **attributes)
    end

    def key(purl_type, name, version)
      PackageMetadata::API::PackageVersionKey.new(purl_type: purl_type, name: name, version: version)
    end

    def lookup(*keys)
      described_class.package_versions(keys)
    end

    context 'when PMDB has the version and its publish date' do
      it 'returns it as found' do
        expect(lookup(key('npm', 'lodash', '4.17.21'))).to contain_exactly(have_attributes(
          purl_type: 'npm', name: 'lodash', version: '4.17.21', published_at: published_at, status: :found
        ))
      end
    end

    context 'when PMDB does not have the version' do
      it 'returns it as unknown' do
        expect(lookup(key('npm', 'left-pad', '1.3.0')))
          .to contain_exactly(have_attributes(published_at: nil, status: :unknown))
      end

      it 'returns it as unknown when PMDB has the version without a publish date' do
        expect(lookup(key('npm', 'react', '18.3.1')))
          .to contain_exactly(have_attributes(published_at: nil, status: :unknown))
      end

      it 'does not match the same name and version in another purl type' do
        expect(lookup(key('pypi', 'lodash', '4.17.21'))).to contain_exactly(have_attributes(status: :unknown))
      end
    end

    context 'when the package versions sync has not finished for the purl type' do
      it 'returns a version PMDB does not have as sync pending' do
        expect(lookup(key('maven', 'junit/junit', '4.13')))
          .to contain_exactly(have_attributes(published_at: nil, status: :sync_pending))
      end

      it 'returns it as sync pending while a snapshot is partway through' do
        create_checkpoint(:maven, full_sync_target_sequence: 1)

        expect(lookup(key('maven', 'junit/junit', '4.13'))).to contain_exactly(have_attributes(status: :sync_pending))
      end

      it 'returns it as sync pending before the first chunk is stored' do
        create_checkpoint(:maven, sequence: 0, chunk: 0)

        expect(lookup(key('maven', 'junit/junit', '4.13'))).to contain_exactly(have_attributes(status: :sync_pending))
      end

      it 'returns a purl type PMDB does not store as unknown' do
        expect(lookup(key('golang', 'github.com/pkg/errors', 'v0.9.1')))
          .to contain_exactly(have_attributes(published_at: nil, status: :unknown))
      end

      it 'returns a purl type whose sync is turned off in settings as unknown' do
        stub_application_setting(package_metadata_purl_types: Enums::Sbom.purl_types.except(:maven).values)

        expect(lookup(key('maven', 'junit/junit', '4.13'))).to contain_exactly(have_attributes(status: :unknown))
      end

      it 'returns a purl type whose sync is turned off in settings as unknown while a snapshot is partway through' do
        create_checkpoint(:maven, full_sync_target_sequence: 1)
        stub_application_setting(package_metadata_purl_types: Enums::Sbom.purl_types.except(:maven).values)

        expect(lookup(key('maven', 'junit/junit', '4.13'))).to contain_exactly(have_attributes(status: :unknown))
      end

      it 'ignores checkpoints of other data types' do
        create(:pm_checkpoint, purl_type: :maven, data_type: :advisories, version_format: :v3)

        expect(lookup(key('maven', 'junit/junit', '4.13'))).to contain_exactly(have_attributes(status: :sync_pending))
      end

      it 'returns the versions PMDB already has as found' do
        create(:pm_published_version,
          purl_type: :maven, name: 'junit/junit', version: '4.12', published_at: published_at)

        expect(lookup(key('maven', 'junit/junit', '4.12')))
          .to contain_exactly(have_attributes(published_at: published_at, status: :found))
      end

      it 'returns a version PMDB has without a publish date as unknown' do
        create(:pm_published_version, purl_type: :maven, name: 'junit/junit', version: '4.12', published_at: nil)

        expect(lookup(key('maven', 'junit/junit', '4.12'), key('maven', 'junit/junit', '4.13')))
          .to match([have_attributes(status: :unknown), have_attributes(status: :sync_pending)])
      end
    end

    it 'returns the results in request order across purl types' do
      keys = [key('pypi', 'requests', '2.32.3'), key('npm', 'left-pad', '1.3.0'), key('npm', 'lodash', '4.17.21')]

      results = lookup(*keys)

      expect(results.map(&:name)).to eq(%w[requests left-pad lodash])
    end

    it 'matches a Symbol name and a numeric version as Strings' do
      create(:pm_published_version, purl_type: :npm, name: 'left-pad', version: '2', published_at: published_at)

      expect(lookup(key(:npm, :lodash, '4.17.21'), key('npm', 'left-pad', 2))).to contain_exactly(
        have_attributes(name: 'lodash', version: '4.17.21', status: :found),
        have_attributes(name: 'left-pad', version: '2', status: :found)
      )
    end

    it 'returns one result for a key requested twice' do
      expect(lookup(key('npm', 'lodash', '4.17.21'), key(:npm, 'lodash', '4.17.21'))).to contain_exactly(
        have_attributes(name: 'lodash', status: :found)
      )
    end

    describe 'queries' do
      it 'runs none for an empty batch', :aggregate_failures do
        result = nil

        expect { result = lookup }.not_to exceed_query_limit(0)
        expect(result).to eq([])
      end

      it 'runs one per purl type, however many keys', :aggregate_failures do
        one_key = [key('npm', 'lodash', '4.17.21')]
        control = ActiveRecord::QueryRecorder.new { lookup(*one_key) }
        many_keys = [key('npm', 'react', '18.3.1'), *one_key]

        expect(control.count).to eq(1)
        expect { lookup(*many_keys) }.not_to exceed_query_limit(control)
        expect { lookup(*many_keys, key('pypi', 'requests', '2.32.3')) }.not_to exceed_query_limit(2)
      end

      it 'adds one for the sync status when versions are missing' do
        keys = [key('npm', 'left-pad', '1.3.0'), key('pypi', 'flask', '3.0.0'), key('maven', 'junit/junit', '4.13')]

        expect { lookup(*keys) }.not_to exceed_query_limit(4)
      end

      it 'adds none when the missing versions are of purl types PMDB does not sync' do
        stub_application_setting(package_metadata_purl_types: Enums::Sbom.purl_types.except(:maven).values)
        keys = [key('golang', 'github.com/pkg/errors', 'v0.9.1'), key('maven', 'junit/junit', '4.13')]

        expect { lookup(*keys) }.not_to exceed_query_limit(2)
      end
    end

    describe 'errors' do
      it 'raises API::Error with the database error as its cause', :aggregate_failures do
        allow(PackageMetadata::DataStore::Queries::PublishedVersions)
          .to receive(:published_versions).and_raise(ActiveRecord::QueryCanceled, 'canceling statement')

        expect { lookup(key('npm', 'lodash', '4.17.21')) }.to raise_error(
          described_class::Error, 'Package versions lookup failed: ActiveRecord::QueryCanceled'
        ) { |error| expect(error.cause).to be_a(ActiveRecord::QueryCanceled) }
      end

      it 'raises API::Error when the database connection is lost' do
        allow(PackageMetadata::DataStore::Queries::Checkpoints)
          .to receive(:package_versions_sync_pending_purl_types).and_raise(ActiveRecord::ConnectionNotEstablished)

        expect { lookup(key('maven', 'junit/junit', '4.13')) }.to raise_error(described_class::Error)
      end

      it 'raises any other database error as it is' do
        allow(PackageMetadata::DataStore::Queries::PublishedVersions)
          .to receive(:published_versions).and_raise(ActiveRecord::StatementInvalid, 'PG::UndefinedColumn')

        expect { lookup(key('npm', 'lodash', '4.17.21')) }.to raise_error(ActiveRecord::StatementInvalid)
      end
    end

    describe 'validation' do
      before do
        stub_const("#{described_class}::MAX_PACKAGE_VERSIONS", 1)
      end

      it 'raises for more than MAX_PACKAGE_VERSIONS distinct keys' do
        expect { lookup(key('npm', 'a', '1'), key('npm', 'b', '1')) }
          .to raise_error(ArgumentError, /At most 1 package versions per call, got 2/)
      end

      it 'counts distinct keys against MAX_PACKAGE_VERSIONS' do
        expect(lookup(key('npm', 'lodash', '4.17.21'), key('npm', 'lodash', '4.17.21')).size).to eq(1)
      end

      it 'raises for an unknown purl type before querying' do
        expect(PackageMetadata::DataStore::Queries::PublishedVersions).not_to receive(:published_versions)
        expect { lookup(key('not_a_purl_type', 'lodash', '4.17.21')) }
          .to raise_error(ArgumentError, 'Unknown purl types: not_a_purl_type')
      end
    end
  end

  describe 'advisory reads' do
    let_it_be(:advisory) do
      create(:pm_advisory, cvss_v3: 'CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H', urls: ['https://example.com/a'])
    end

    let_it_be(:affected) do
      create(:pm_affected_package, advisory: advisory, purl_type: :npm, package_name: 'lodash',
        affected_range: '<4.17.21', solution: 'Upgrade to 4.17.21')
    end

    let_it_be(:other) { create(:pm_affected_package, purl_type: :npm, package_name: 'react') }

    let(:components) { [Hashie::Mash.new(purl_type: 'npm', name: 'lodash')] }

    let(:expected) do
      have_attributes(
        class: PackageMetadata::API::AffectedPackage,
        purl_type: 'npm', package_name: 'lodash', affected_range: '<4.17.21', distro_version: '',
        solution_text: 'Upgrade to 4.17.21',
        advisory: have_attributes(
          class: PackageMetadata::API::Advisory,
          advisory_xid: advisory.advisory_xid, source_xid: advisory.source_xid, title: advisory.title,
          description: advisory.description, identifiers: advisory.identifiers, urls: ['https://example.com/a'],
          cvss_v3: an_instance_of(CvssSuite::Cvss31)
        )
      )
    end

    describe '.each_affected_package_batch' do
      it 'yields value objects for the matching packages only' do
        expect(described_class.each_affected_package_batch(components).to_a).to match([[expected]])
      end

      it 'loads advisories with the packages, whatever the number of packages' do
        control = ActiveRecord::QueryRecorder.new { described_class.each_affected_package_batch(components).to_a }

        create(:pm_affected_package, purl_type: :npm, package_name: 'lodash')

        expect { described_class.each_affected_package_batch(components).to_a }.not_to exceed_query_limit(control)
      end
    end

    describe '.affected_packages_for_package' do
      it 'returns value objects for the package' do
        expect(described_class.affected_packages_for_package(name: 'lodash', purl_type: 'npm')).to match([expected])
      end

      it 'parses CVSS vectors only when they are read' do
        expect(CvssSuite).not_to receive(:new)

        described_class.affected_packages_for_package(name: 'lodash', purl_type: 'npm')
      end
    end
  end

  describe 'malware advisory reads' do
    let_it_be(:malware_advisory) { create(:pm_malware_advisory) }
    let_it_be(:withdrawn) { create(:pm_malware_advisory, withdrawn_date: Date.current) }

    let_it_be(:active) do
      create(:pm_malware_affected_package, malware_advisory: malware_advisory, package_name: 'evil',
        affected_range: '=1.0.0')
    end

    let_it_be(:withdrawn_package) do
      create(:pm_malware_affected_package, malware_advisory: withdrawn, package_name: 'evil')
    end

    let(:components) { [Hashie::Mash.new(purl_type: 'npm', name: 'evil')] }

    let(:expected_advisory) do
      have_attributes(
        class: PackageMetadata::API::MalwareAdvisory,
        advisory_xid: malware_advisory.advisory_xid, source_xid: malware_advisory.source_xid,
        title: malware_advisory.title, description: malware_advisory.description,
        identifiers: malware_advisory.identifiers, urls: malware_advisory.urls
      )
    end

    describe '.each_malware_affected_package_batch' do
      it 'yields value objects with their advisory, leaving out withdrawn advisories' do
        expect(described_class.each_malware_affected_package_batch(components).to_a).to match([[
          have_attributes(purl_type: 'npm', package_name: 'evil', affected_range: '=1.0.0',
            malware_advisory: expected_advisory)
        ]])
      end

      it 'loads advisories with the packages, whatever the number of packages' do
        control = ActiveRecord::QueryRecorder.new do
          described_class.each_malware_affected_package_batch(components).to_a
        end

        create(:pm_malware_affected_package, package_name: 'evil')

        expect { described_class.each_malware_affected_package_batch(components).to_a }
          .not_to exceed_query_limit(control)
      end
    end

    describe '.active_malware_affected_packages' do
      it 'returns value objects without their advisory, leaving out withdrawn advisories' do
        expect(described_class.active_malware_affected_packages(components)).to match([
          have_attributes(package_name: 'evil', affected_range: '=1.0.0', malware_advisory: nil)
        ])
      end
    end

    describe '.malware_affected_packages_for_package' do
      it 'returns the value objects whose range matches the version', :aggregate_failures do
        expect(described_class.malware_affected_packages_for_package(name: 'evil', purl_type: 'npm', version: '1.0.0'))
          .to match([have_attributes(package_name: 'evil', malware_advisory: expected_advisory)])
        expect(described_class.malware_affected_packages_for_package(name: 'evil', purl_type: 'npm', version: '2.0.0'))
          .to be_empty
      end
    end
  end

  describe '.cve_enrichments' do
    let_it_be(:enrichment) { create(:pm_cve_enrichment, cve: 'CVE-2024-0001', epss_score: 0.5, is_known_exploit: true) }
    let_it_be(:other) { create(:pm_cve_enrichment, cve: 'CVE-2024-0002') }

    it 'returns value objects for the requested CVEs' do
      expect(described_class.cve_enrichments(%w[CVE-2024-0001 CVE-2024-9999])).to contain_exactly(
        PackageMetadata::API::CveEnrichment.new(cve: 'CVE-2024-0001', epss_score: 0.5, is_known_exploit: true)
      )
    end
  end

  describe 'advisory sync state' do
    let_it_be(:synced_at) { Time.zone.parse('2024-06-01 12:00:00 UTC') }

    before_all do
      create(:pm_checkpoint, :advisories, purl_type: :npm, sequence: synced_at.to_i)
      create(:pm_checkpoint, data_type: 'licenses', purl_type: :pypi, sequence: synced_at.to_i)
    end

    describe '.advisories_synced_since?' do
      it 'is true only for purl types with advisories synced since the timestamp', :aggregate_failures do
        expect(described_class.advisories_synced_since?(synced_at - 1.minute, %w[npm])).to be(true)
        expect(described_class.advisories_synced_since?(synced_at + 1.minute, %w[npm])).to be(false)
        expect(described_class.advisories_synced_since?(synced_at - 1.minute, %w[pypi])).to be(false)
      end
    end

    describe '.advisory_sync_status' do
      it 'returns the last advisory sequence per purl type' do
        expect(described_class.advisory_sync_status).to eq('npm' => synced_at.to_i)
      end
    end
  end

  describe '.license_reader' do
    let_it_be(:package) do
      create(:pm_package, purl_type: :npm, name: 'camelcase', default_license_names: ['MIT'],
        other_licenses: [{ license_names: ['Apache-2.0'], versions: ['1.0.0'] }])
    end

    let_it_be(:unlicensed_package) do
      create(:pm_package, purl_type: :npm, name: 'cliui', default_license_names: [], other_licenses: [])
    end

    let(:reader) { described_class.license_reader }
    let(:components) { [Hashie::Mash.new(purl_type: 'npm', name: 'camelcase')] }

    it 'returns packages that resolve licenses per version', :aggregate_failures do
      packages = reader.packages_for(components)

      expect(packages).to contain_exactly(have_attributes(purl_type: 'npm', name: 'camelcase'))
      expect(packages.first.licenses_for('2.0.0')).to eq(
        PackageMetadata::API::LicenseSet.new(spdx_identifiers: ['MIT'], spdx_expressions: [])
      )
      expect(packages.first.licenses_for('1.0.0')).to eq(
        PackageMetadata::API::LicenseSet.new(spdx_identifiers: ['Apache-2.0'], spdx_expressions: [])
      )
    end

    it 'returns SPDX expressions when the package has them' do
      license = create(:pm_license, :with_expression)
      create(:pm_package, purl_type: :npm, name: 'yargs').update!(licenses: [[license.id], '00000001', '99999999', []])

      set = reader.packages_for([Hashie::Mash.new(purl_type: 'npm', name: 'yargs')]).first.licenses_for('1.0.0')

      expect(set.spdx_expressions).to eq(['MIT OR Apache-2.0'])
    end

    it 'returns packages that know only versions within their license data', :aggregate_failures do
      package = reader.packages_for(components).first

      expect(package.version_known?('2.0.0')).to be(true)
      expect(package.version_known?('100000000')).to be(false)
    end

    it 'returns nil for a version with no licenses' do
      expect(reader.packages_for([Hashie::Mash.new(purl_type: 'npm', name: 'cliui')]).first.licenses_for('1.0.0'))
        .to be_nil
    end

    it 'loads the license table once per reader' do
      package = reader.packages_for(components).first
      package.licenses_for('2.0.0')

      expect { package.licenses_for('1.0.0') }.not_to exceed_query_limit(0)
    end
  end

  describe PackageMetadata::API::Advisory, '.deserialize_urls' do
    it 'parses a PostgreSQL array literal' do
      expect(described_class.deserialize_urls('{https://a.example,https://b.example}'))
        .to eq(%w[https://a.example https://b.example])
    end
  end
end
