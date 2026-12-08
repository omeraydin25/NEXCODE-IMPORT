# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::DataStore::PackageVersions, feature_category: :software_composition_analysis do
  def version(purl_type: 'npm', name: 'left-pad', version: '1.0.0', release_date: '1442394237')
    PackageMetadata::DataObjects::PackageVersion.new(
      purl_type: purl_type, name: name, version: version, release_date: release_date
    )
  end

  def stored
    PackageMetadata::PublishedVersion.order(:name, :version)
  end

  describe '.upsert' do
    subject(:upsert) { described_class.upsert(data_objects) }

    context 'with new versions' do
      let(:data_objects) do
        [version, version(purl_type: 'pypi', name: 'requests', version: '2.0.0', release_date: nil)]
      end

      it 'stores each version with its publish date' do
        upsert

        expect(stored).to contain_exactly(
          have_attributes(purl_type: 'npm', name: 'left-pad', version: '1.0.0',
            published_at: Time.zone.at(1442394237)),
          have_attributes(purl_type: 'pypi', name: 'requests', version: '2.0.0', published_at: nil)
        )
      end

      it 'writes inside the PMDB transaction' do
        expect(PackageMetadata::ApplicationRecord).to receive(:transaction).and_call_original

        upsert
      end

      it { is_expected.to be_nil }

      context 'when the slice is larger than one statement allows' do
        before do
          stub_const("#{described_class}::MAX_ROWS_PER_STATEMENT", 1)
        end

        it 'writes one statement per batch, in one transaction', :aggregate_failures do
          expect(PackageMetadata::ApplicationRecord).to receive(:transaction).once.and_call_original
          expect(PackageMetadata::PublishedVersion).to receive(:upsert_all).twice.and_call_original

          upsert

          expect(stored.count).to eq(2)
        end
      end
    end

    context 'when a version is already stored' do
      let!(:existing) do
        create(:pm_published_version, purl_type: 'npm', name: 'left-pad', version: '1.0.0',
          published_at: Time.zone.at(1442394237), created_at: 2.days.ago, updated_at: 2.days.ago)
      end

      context 'with a different publish date' do
        let(:data_objects) { [version(release_date: '1500000000')] }

        it 'updates the publish date and updated_at, and keeps created_at', :aggregate_failures do
          expect { upsert }.not_to change { PackageMetadata::PublishedVersion.count }

          expect(existing.reload).to have_attributes(
            published_at: Time.zone.at(1500000000),
            created_at: be_within(1.second).of(2.days.ago),
            updated_at: be_within(1.minute).of(Time.current)
          )
        end
      end

      context 'without a publish date' do
        let(:data_objects) { [version(release_date: nil)] }

        it 'keeps the stored publish date' do
          expect { upsert }.not_to change { existing.reload.attributes }
        end
      end

      context 'with the same publish date' do
        let(:data_objects) { [version] }

        it 'leaves the row unchanged' do
          expect { upsert }.not_to change { existing.reload.updated_at }
        end
      end
    end

    context 'when a slice repeats a version' do
      let(:data_objects) { [version(release_date: '1442394237'), version(release_date: '1500000000')] }

      it 'stores the last one' do
        upsert

        expect(stored).to contain_exactly(have_attributes(published_at: Time.zone.at(1500000000)))
      end

      context 'when the last one has no publish date' do
        let(:data_objects) { [version(release_date: '1442394237'), version(release_date: nil)] }

        it 'keeps the publish date' do
          upsert

          expect(stored).to contain_exactly(have_attributes(published_at: Time.zone.at(1442394237)))
        end
      end
    end

    context 'with a purl type that has no partition' do
      let(:data_objects) { [version, version(purl_type: 'golang', name: 'example.com/mod')] }

      it 'skips it, stores the rest and logs the skip', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
          message: 'Skipped package versions for a purl type without a partition',
          count: 1,
          purl_types: ['golang']
        ))

        upsert

        expect(stored).to contain_exactly(have_attributes(name: 'left-pad'))
      end
    end

    context 'with an invalid version' do
      let(:data_objects) { [version, version(name: 'a' * 513)] }

      it 'skips it, stores the rest and logs the skip', :aggregate_failures do
        expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
          message: 'Skipped invalid package versions', count: 1, purl_types: ['npm'],
          invalid_versions: [
            { name: "#{'a' * 252}...", version: '1.0.0', errors: { name: [a_string_including('too long')] } }
          ]
        ))

        upsert

        expect(stored).to contain_exactly(have_attributes(name: 'left-pad'))
      end
    end

    context 'with no versions to store' do
      let(:data_objects) { [version(purl_type: 'golang')] }

      it 'runs no write' do
        expect(PackageMetadata::ApplicationRecord).not_to receive(:transaction)

        upsert
      end

      it { is_expected.to be_nil }
    end
  end

  describe 'PARTITIONED_PURL_TYPES' do
    it 'matches the partitions of pm_published_versions' do
      bounds = PackageMetadata::PublishedVersion.connection.select_values(<<~SQL)
        SELECT pg_get_expr(child.relpartbound, child.oid)
        FROM pg_inherits
        JOIN pg_class child ON child.oid = pg_inherits.inhrelid
        WHERE pg_inherits.inhparent = 'pm_published_versions'::regclass
      SQL
      partition_values = bounds.map { |bound| Integer(bound[/\d+/], 10) }

      expect(partition_values.map { |value| Enums::Sbom.purl_types.key(value).to_s })
        .to match_array(described_class::PARTITIONED_PURL_TYPES)
    end
  end
end
