# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::Ingestion::Advisory::IngestionService, feature_category: :software_composition_analysis do
  describe '.execute', :freeze_time do
    using RSpec::Parameterized::TableSyntax

    subject(:execute) { described_class.execute(import_data) }

    let(:recent_advisories) { ds_advisories + cs_advisories }
    let(:old_advisories) { build_list(:pm_advisory_data_object, 5, published_date: Time.zone.now - 14.days - 1.second) }
    let(:import_data) { recent_advisories + old_advisories }

    let(:ds_advisories) do
      build_list(:pm_advisory_data_object, 5, source_xid: 'glad',
        published_date: Time.zone.now - 13.days)
    end

    let(:cs_advisories) do
      build_list(:pm_advisory_data_object, 5, source_xid: 'trivy-db',
        published_date: Time.zone.now - 13.days)
    end

    before do
      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
    end

    it 'publishes only recently ingested advisories to the event store' do
      received_events = []
      allow(Gitlab::EventStore).to receive(:publish) do |event|
        received_events << event
      end

      execute

      received_advisory_ids = received_events.map { |event| event.data[:advisory_id] }
      received_advisories = PackageMetadata::Advisory.where(id: received_advisory_ids)
                                                     .pluck(:source_xid, :advisory_xid)
      expected = recent_advisories.map { |obj| [obj.source_xid, obj.advisory_xid] }

      expect(received_advisories).to match_array(expected)

      expect(Gitlab::AppJsonLogger).to have_received(:info)
        .with(message: 'Queued scan for advisory', source_xid: be_present, advisory_xid: be_present)
        .at_least(:once)
    end

    context 'when sync_mode is given' do
      subject(:execute) { described_class.execute(import_data, sync_mode: 'full') }

      it 'adds it to the queued scan log' do
        execute

        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(message: 'Queued scan for advisory', source_xid: be_present, advisory_xid: be_present,
            sync_mode: 'full')
          .at_least(:once)
      end
    end

    # V3SyncService treats the return value as "was the slice persisted" and only
    # advances a checkpoint on a truthy one.
    it 'returns true' do
      expect(execute).to be(true)
    end

    it 'uses package metadata application record transactions' do
      expect(PackageMetadata::ApplicationRecord).to receive(:transaction)
      execute
    end

    it 'marks the queued advisories' do
      execute

      expect(PackageMetadata::Advisory.where.not(scan_queued_at: nil).pluck(:advisory_xid))
        .to match_array(recent_advisories.map(&:advisory_xid))
    end

    it 'marks them in the upsert transaction' do
      allow(PackageMetadata::Advisory).to receive(:mark_scan_queued!).and_raise(StandardError)

      expect { execute }.to raise_error(StandardError).and not_change(PackageMetadata::Advisory, :count)
    end

    context 'when the skip_unchanged_advisory_scans feature flag is disabled' do
      before do
        stub_feature_flags(skip_unchanged_advisory_scans: false)
      end

      it 'does not mark them' do
        execute

        expect(PackageMetadata::Advisory.where.not(scan_queued_at: nil)).not_to exist
      end
    end

    it 'adds new advisories and affected packages' do
      expect { execute }
        .to change { PackageMetadata::Advisory.count }.by(import_data.size)
                                                      .and change {
                                                        PackageMetadata::AffectedPackage.count
                                                      }.by(import_data.size)
    end

    context 'when advisories are imported again without a scan input change' do
      let(:import_data) { recent_advisories + old_advisories }

      before do
        stored = recent_advisories + old_advisories
        described_class.execute(stored)
        PackageMetadata::Advisory.update_all(scan_queued_at: nil)
        stored.each { |data_object| data_object.title = 'new title' }
      end

      it 'does not publish them and logs the skipped scans' do
        expect(Gitlab::EventStore).not_to receive(:publish)

        execute

        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(message: 'Skipped scan for unchanged advisory', source_xid: be_present, advisory_xid: be_present)
          .exactly(recent_advisories.size).times
      end

      context 'when the previous scans were lost' do
        let(:queued_at) { 1.hour.ago.change(usec: 0) }

        before do
          PackageMetadata::Advisory.update_all(scan_queued_at: queued_at)
        end

        it 'keeps their marker so the scan already queued can clear it' do
          execute

          expect(PackageMetadata::Advisory.distinct.pluck(:scan_queued_at)).to contain_exactly(queued_at)
        end

        it 'queues the recent ones again' do
          expect(Gitlab::EventStore).to receive(:publish).exactly(recent_advisories.size).times

          execute
        end

        it 'keeps every marker, the upsert does not clear them' do
          execute

          expect(PackageMetadata::Advisory.where(scan_queued_at: nil)).not_to exist
        end
      end

      it 'still updates them' do
        execute

        expect(PackageMetadata::Advisory.pluck(:title)).to all(eq('new title'))
      end

      context 'when sync_mode is given' do
        subject(:execute) { described_class.execute(import_data, sync_mode: 'delta') }

        it 'adds it to the skipped scan log' do
          execute

          expect(Gitlab::AppJsonLogger).to have_received(:info)
            .with(message: 'Skipped scan for unchanged advisory', source_xid: be_present, advisory_xid: be_present,
              sync_mode: 'delta')
            .exactly(recent_advisories.size).times
        end
      end

      context 'when the slice also has a changed and a new advisory' do
        let(:changed_advisory) { recent_advisories.first }
        let(:new_advisory) { build(:pm_advisory_data_object, published_date: Time.zone.now - 1.day) }
        let(:import_data) { recent_advisories + [new_advisory] }

        before do
          changed_advisory.cvss_v3 = 'CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H'
        end

        it 'publishes only those two' do
          received_events = []
          allow(Gitlab::EventStore).to receive(:publish) { |event| received_events << event }

          execute

          published = PackageMetadata::Advisory.where(id: received_events.map { |event| event.data[:advisory_id] })
            .pluck(:advisory_xid)
          expect(published).to contain_exactly(changed_advisory.advisory_xid, new_advisory.advisory_xid)
          expect(PackageMetadata::Advisory.where.not(scan_queued_at: nil).pluck(:advisory_xid))
            .to contain_exactly(changed_advisory.advisory_xid, new_advisory.advisory_xid)
        end
      end

      context 'when the skip_unchanged_advisory_scans feature flag is disabled' do
        before do
          stub_feature_flags(skip_unchanged_advisory_scans: false)
        end

        it 'publishes them without detecting changes' do
          expect(PackageMetadata::Ingestion::Advisory::ChangeDetectionTask).not_to receive(:execute)
          expect(Gitlab::EventStore).to receive(:publish).exactly(recent_advisories.size).times

          execute
        end
      end
    end

    context 'when an advisory has no published date' do
      let(:undated_advisory) { build(:pm_advisory_data_object, published_date: nil) }
      let(:import_data) { recent_advisories + [undated_advisory] }

      it 'still ingests and publishes the rest of the slice' do
        expect(Gitlab::EventStore).to receive(:publish).exactly(recent_advisories.size).times

        execute

        expect(PackageMetadata::Advisory.where(advisory_xid: undated_advisory.advisory_xid)).not_to exist
      end
    end

    context 'when import_data contains false positive advisories from glad' do
      let(:false_positive_glad) do
        build(:pm_advisory_data_object, source_xid: 'glad', title: 'False positive',
          published_date: Time.zone.now - 1.day)
      end

      let(:false_positive_glad_mixed_case) do
        build(:pm_advisory_data_object, source_xid: 'glad', title: 'false positive',
          published_date: Time.zone.now - 1.day)
      end

      let(:false_positive_trivy) do
        build(:pm_advisory_data_object, source_xid: 'trivy-db', title: 'False positive',
          published_date: Time.zone.now - 1.day)
      end

      let(:import_data) { [false_positive_glad, false_positive_glad_mixed_case, false_positive_trivy] }

      it 'does not create DB records for glad false positive advisories' do
        execute

        expect(PackageMetadata::Advisory.where(source_xid: 'glad')).not_to exist
      end

      it 'does not skip false positive advisories from other sources' do
        execute

        expect(PackageMetadata::Advisory.where(source_xid: 'trivy-db').count).to eq(1)
      end

      it 'does not publish events for glad false positive advisories' do
        received_events = []
        allow(Gitlab::EventStore).to receive(:publish) { |e| received_events << e }

        execute

        received_advisory_ids = received_events.map { |event| event.data[:advisory_id] }
        received_advisories = PackageMetadata::Advisory.where(id: received_advisory_ids)
                                                       .pluck(:source_xid)
        expect(received_advisories).not_to include('glad')
      end

      it 'logs skipped false positive advisories' do
        execute

        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(message: 'Skipped false positive advisory', source_xid: 'glad', advisory_xid: be_present)
          .twice
      end
    end

    context 'when error occurs' do
      let(:valid_advisory) do
        build(:pm_advisory_data_object, advisory_xid: 'valid-advisory',
          affected_packages: [build(:pm_affected_package_data_object,
            package_name: 'package-with-valid-advisory')])
      end

      let(:invalid_advisory) do
        build(:pm_advisory_data_object, identifiers: [{ key: 'invalid-json' }], advisory_xid: 'invalid-advisory',
          affected_packages: [build(:pm_affected_package_data_object,
            package_name: 'package-with-invalid-advisory')])
      end

      let(:import_data) { [invalid_advisory, valid_advisory] }

      context 'when an advisory fails json validation but the affected packages are valid' do
        it 'does not create DB records for the affected package belonging to the invalid advisory' do
          execute

          expect(PackageMetadata::AffectedPackage.where(package_name: 'package-with-invalid-advisory')).not_to exist
        end

        it 'only adds a single advisory and affected package to the DB' do
          expect { execute }
            .to change { PackageMetadata::Advisory.count }.from(0).to(1)
            .and change { PackageMetadata::AffectedPackage.count }.from(0).to(1)
        end

        it 'associates the affected package with the parent advisory' do
          execute

          advisory = PackageMetadata::Advisory.where(advisory_xid: valid_advisory.advisory_xid).first
          expect(advisory.affected_packages.first.package_name).to eql('package-with-valid-advisory')
        end
      end

      context 'when the error is unrecoverable' do
        it 'rolls back changes' do
          expect(PackageMetadata::Ingestion::Advisory::AdvisoryIngestionTask)
            .to receive(:execute).and_raise(StandardError)
          expect { execute }
          .to raise_error(StandardError)
          .and not_change(PackageMetadata::AffectedPackage, :count)
          .and not_change(PackageMetadata::Advisory, :count)
        end
      end
    end
  end
end
