# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::Ingestion::Advisory::ChangeDetectionTask, feature_category: :software_composition_analysis do
  describe '.execute' do
    using RSpec::Parameterized::TableSyntax

    subject(:execute) { described_class.execute(import_data, stored_advisories) }

    # @note Stores the advisories as if their scans had already run.
    def store_scanned(*data_objects)
      PackageMetadata::Ingestion::Advisory::IngestionService.execute(data_objects)
      PackageMetadata::Advisory.update_all(scan_queued_at: nil)
    end

    let(:stored) do
      build(:pm_advisory_data_object, source_xid: 'trivy-db', affected_packages: [
        build(:pm_affected_package_data_object, :os_advisory,
          versions: [{ number: '1.2.3', commit: { tags: ['v1.2.3'], sha: '295cf07788', timestamp: '20190626162700' } }],
          overridden_advisory_fields: { cvss_v3: 'CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H' }),
        build(:pm_affected_package_data_object, purl_type: 'pypi', package_name: 'Matching_Name')
      ])
    end

    let(:reimported) { Marshal.load(Marshal.dump(stored)) }
    let(:reimported_package) { reimported.affected_packages.first }
    let(:key) { [stored.advisory_xid, stored.source_xid] }
    let(:import_data) { [reimported] }
    let(:stored_advisories) { PackageMetadata::Ingestion::Advisory::StoredAdvisories.new(import_data) }

    context 'when the advisory is new' do
      it 'returns it' do
        expect(execute).to contain_exactly(key)
      end
    end

    context 'when the advisory is already stored' do
      before do
        store_scanned(stored)
      end

      context 'when nothing changed' do
        it { is_expected.to be_empty }
      end

      context 'when the package lookup runs in several batches' do
        let(:import_data) { [reimported, other_reimported] }

        let(:other_stored) { build(:pm_advisory_data_object, source_xid: 'trivy-db') }
        let(:other_reimported) { Marshal.load(Marshal.dump(other_stored)) }

        before do
          stub_const("#{described_class}::PACKAGE_LOOKUP_BATCH_SIZE", 1)
          store_scanned(other_stored)
        end

        it { is_expected.to be_empty }

        it 'still sees a changed package in a later batch' do
          other_reimported.affected_packages.first.affected_range = '<5.2.1.2'

          expect(execute).to contain_exactly([other_stored.advisory_xid, other_stored.source_xid])
        end
      end

      context 'when nothing changed but the last scan has not run' do
        let(:task) { described_class.new(import_data, stored_advisories) }

        before do
          PackageMetadata::Advisory.update_all(scan_queued_at: Time.current)
        end

        it 'queues it again and lists it as unscanned' do
          expect(task.execute).to contain_exactly(key)
          expect(task.unscanned).to contain_exactly(key)
        end

        context 'when a scan input changed too' do
          before do
            reimported_package.affected_range = '<5.2.1.2'
          end

          it 'does not list it as unscanned' do
            expect(task.execute).to contain_exactly(key)
            expect(task.unscanned).to be_empty
          end
        end
      end

      context 'when only fields a scan does not use changed' do
        before do
          reimported.title = 'new title'
          reimported.description = 'new description'
          reimported.urls = ['https://example.com/new']
          reimported_package.overridden_advisory_fields = {}
        end

        it { is_expected.to be_empty }
      end

      context 'when the same advisory comes from another source' do
        before do
          reimported.source_xid = 'glad'
        end

        it { is_expected.to contain_exactly([stored.advisory_xid, 'glad']) }
      end

      context 'when a scan input of the advisory changed' do
        where(:field, :value) do
          :cvss_v2        | 'AV:N/AC:L/Au:N/C:P/I:P/A:P'
          :cvss_v3        | 'CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H'
          :cvss_v4        | nil
          :published_date | Date.new(2020, 1, 1)
        end

        with_them do
          before do
            reimported.public_send(:"#{field}=", value)
          end

          it { is_expected.to contain_exactly(key) }
        end
      end

      context 'when a CVE was added to the identifiers' do
        before do
          reimported.identifiers += [build(:pm_identifier, :cve)]
        end

        it { is_expected.to contain_exactly(key) }
      end

      context 'when a scan input of an affected package changed' do
        where(:field, :value) do
          :affected_range | '<5.2.1.2'
          :fixed_versions | %w[5.2.1.2]
          :solution       | 'Upgrade to 5.2.1.2'
          :versions       | []
          :distro_version | 'debian 10'
        end

        with_them do
          before do
            reimported_package.public_send(:"#{field}=", value)
          end

          it { is_expected.to contain_exactly(key) }
        end
      end

      context 'when an affected package was added' do
        before do
          reimported.affected_packages << build(:pm_affected_package_data_object, :os_advisory)
        end

        it { is_expected.to contain_exactly(key) }
      end

      context 'when an affected package was removed' do
        before do
          reimported.affected_packages.pop
        end

        it { is_expected.to be_empty }
      end

      context 'when every affected package of one advisory was removed' do
        let(:import_data) { [reimported, other_reimported] }

        let(:other_stored) { build(:pm_advisory_data_object, source_xid: 'trivy-db') }
        let(:other_reimported) { Marshal.load(Marshal.dump(other_stored)) }

        before do
          store_scanned(other_stored)
          reimported.affected_packages = []
        end

        it { is_expected.to be_empty }
      end
    end

    context 'when the advisory is stored without affected packages' do
      let(:reimported) do
        Marshal.load(Marshal.dump(stored)).tap do |data_object|
          data_object.affected_packages = [build(:pm_affected_package_data_object)]
        end
      end

      before do
        stored.affected_packages = []
        store_scanned(stored)
      end

      it { is_expected.to contain_exactly(key) }
    end

    context 'when an affected package fails validation' do
      where(:invalid_attributes) do
        [
          [{ fixed_versions: (1..11).map { |i| "1.0.#{i}" } }],
          [{ overridden_advisory_fields: { cvss_v2: '(AV:N/AC:M/Au:N/C:N/I:P/A:N)' } }]
        ]
      end

      with_them do
        before do
          stored.affected_packages << build(:pm_affected_package_data_object, **invalid_attributes)
          store_scanned(stored)
        end

        it { is_expected.to be_empty }
      end
    end

    context 'when two stored advisories share an affected package' do
      let(:import_data) { [reimported, other_reimported] }

      let(:other_stored) do
        build(:pm_advisory_data_object, source_xid: 'trivy-db',
          affected_packages: [Marshal.load(Marshal.dump(stored.affected_packages.first))])
      end

      let(:other_reimported) { Marshal.load(Marshal.dump(other_stored)) }

      before do
        other_stored.affected_packages.first.affected_range = '<1.0.0'
        store_scanned(stored, other_stored)
        other_reimported.affected_packages.first.affected_range = '<2.0.0'
      end

      it 'compares each advisory with its own packages' do
        expect(execute).to contain_exactly([other_stored.advisory_xid, other_stored.source_xid])
      end
    end

    context 'when the CVSS v2 vector is wrapped in parentheses' do
      before do
        stored.cvss_v2 = '(AV:N/AC:M/Au:N/C:N/I:P/A:N)'
        store_scanned(stored)
      end

      it { is_expected.to be_empty }
    end
  end
end
