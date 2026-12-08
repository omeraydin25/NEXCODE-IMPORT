# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::PublishedVersion, feature_category: :software_composition_analysis do
  let(:timestamps) { { created_at: Time.current, updated_at: Time.current } }

  it_behaves_like 'purl_types enum'

  it 'rejects a second row with the same purl type, name and version in the database' do
    existing = create(:pm_published_version)
    duplicate = build(:pm_published_version,
      purl_type: existing.purl_type, name: existing.name, version: existing.version, **timestamps)

    expect { described_class.bulk_insert!([duplicate], validate: false) }
      .to raise_error(ActiveRecord::RecordNotUnique, /pm_published_versions_\d+_pkey/)
  end

  describe 'primary key' do
    it 'is the purl type, name and version' do
      expect(described_class.connection.primary_keys(described_class.table_name))
        .to eq(%w[purl_type name version])
    end

    it 'keeps id indexed for lookups by id' do
      index = described_class.connection.indexes(described_class.table_name)
        .find { |i| i.name == 'index_pm_published_versions_on_id' }

      expect(index).to have_attributes(columns: %w[id], unique: false)
    end
  end

  describe 'partitions' do
    it 'stores each row in the partition of its purl type', :aggregate_failures do
      %i[gem maven npm pypi].each do |purl_type|
        row = create(:pm_published_version, purl_type: purl_type)

        expect(partition_of(row))
          .to eq("gitlab_partitions_static.pm_published_versions_#{Enums::Sbom.purl_types[purl_type]}")
      end
    end

    it 'rejects a purl type that has no partition' do
      unpartitioned = build(:pm_published_version, purl_type: :golang, **timestamps)

      expect { described_class.bulk_insert!([unpartitioned], validate: false) }
        .to raise_error(ActiveRecord::StatementInvalid, /no partition of relation "pm_published_versions" found/)
    end

    it 'indexes publish dates, skipping versions without one' do
      index = described_class.connection.indexes(:pm_published_versions)
        .find { |i| i.name == 'index_pm_published_versions_on_published_at' }

      expect(index).to have_attributes(columns: %w[published_at], where: include('published_at IS NOT NULL'))
    end

    def partition_of(row)
      described_class.where(id: row.id).pick(Arel.sql('tableoid::regclass::text'))
    end
  end

  describe 'validations' do
    subject(:published_version) { build(:pm_published_version) }

    it { is_expected.to validate_presence_of(:purl_type) }
    it { is_expected.to validate_presence_of(:name) }
    it { is_expected.to validate_length_of(:name).is_at_most(512) }
    it { is_expected.to validate_presence_of(:version) }
    it { is_expected.to validate_length_of(:version).is_at_most(512) }
    it { is_expected.to allow_value(nil).for(:published_at) }
  end

  describe 'column limits' do
    it 'stores a name and a version of 512 characters in the database' do
      at_limit = build(:pm_published_version, name: 'a' * 512, version: '1' * 512, **timestamps)

      expect { described_class.bulk_insert!([at_limit], validate: false) }
        .to change { described_class.count }.by(1)
    end

    it 'rejects a name over 512 characters in the database' do
      too_long = build(:pm_published_version, name: 'a' * 513, **timestamps)

      expect { described_class.bulk_insert!([too_long], validate: false) }
        .to raise_error(ActiveRecord::StatementInvalid, /check_eec5d0e91a/)
    end

    it 'rejects a version over 512 characters in the database' do
      too_long = build(:pm_published_version, version: '1' * 513, **timestamps)

      expect { described_class.bulk_insert!([too_long], validate: false) }
        .to raise_error(ActiveRecord::StatementInvalid, /check_6785d0b984/)
    end
  end

  describe '.bulk_upsert!' do
    let_it_be(:existing) { create(:pm_published_version, published_at: 10.days.ago) }
    let(:unique_by) { %i[purl_type name version] }

    it 'keeps created_at and moves updated_at when it updates a row', :aggregate_failures do
      later = 1.day.from_now
      replacement = build(:pm_published_version,
        purl_type: existing.purl_type, name: existing.name, version: existing.version,
        created_at: later, updated_at: later)

      described_class.bulk_upsert!([replacement], unique_by: unique_by)

      stored = described_class.sole
      expect(stored.created_at).to be_within(1.second).of(existing.created_at)
      expect(stored.updated_at).to be_within(1.second).of(later)
    end

    it 'updates the row with the same purl type, name and version', :aggregate_failures do
      new_published_at = 2.days.ago
      replacement = build(:pm_published_version,
        purl_type: existing.purl_type, name: existing.name, version: existing.version,
        published_at: new_published_at, **timestamps)

      expect { described_class.bulk_upsert!([replacement], unique_by: unique_by) }
        .not_to change { described_class.count }

      expect(described_class.sole.published_at).to be_within(1.second).of(new_published_at)
    end

    it 'adds a row for another version of the same package' do
      other_version = build(:pm_published_version,
        purl_type: existing.purl_type, name: existing.name, version: '2.0.0', **timestamps)

      expect { described_class.bulk_upsert!([other_version], unique_by: unique_by) }
        .to change { described_class.count }.by(1)
    end

    it 'adds a row for the same name and version under another purl type' do
      other_purl_type = build(:pm_published_version,
        purl_type: :pypi, name: existing.name, version: existing.version, **timestamps)

      expect { described_class.bulk_upsert!([other_purl_type], unique_by: unique_by) }
        .to change { described_class.count }.by(1)
    end
  end
end
