# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::SnapshotYear, feature_category: :software_composition_analysis do
  subject(:snapshot_year) { build(:pm_snapshot_year) }

  describe 'enums' do
    it_behaves_like 'purl_types enum'
    it { is_expected.to define_enum_for(:data_type).with_values(::Enums::PackageMetadata.data_types) }
    it { is_expected.to define_enum_for(:state).with_values(pending: 0, loading: 1, done: 2, missing: 3, replaying: 4) }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:purl_type) }
    it { is_expected.to validate_presence_of(:data_type) }
    it { is_expected.to validate_presence_of(:state) }
    it { is_expected.to validate_presence_of(:year) }
    it { is_expected.to validate_numericality_of(:year).only_integer.is_in(2000..9999) }
    it { is_expected.to validate_numericality_of(:chunk).only_integer.is_greater_than_or_equal_to(0).allow_nil }
    it { is_expected.to validate_numericality_of(:snapshot_until).only_integer.allow_nil }
    it { is_expected.to validate_numericality_of(:shard_count).only_integer.is_greater_than(0).allow_nil }
  end

  describe 'scopes' do
    describe '.for_registry' do
      it 'returns the rows of one data type and purl type' do
        row = create(:pm_snapshot_year)
        create(:pm_snapshot_year, purl_type: :pypi)
        create(:pm_snapshot_year, data_type: :advisories)

        expect(described_class.for_registry('package_versions', 'npm')).to contain_exactly(row)
      end
    end

    describe '.due' do
      it 'returns pending and loading rows, and missing rows past their retry time' do
        freeze_time do
          due = [
            create(:pm_snapshot_year, state: :pending),
            create(:pm_snapshot_year, state: :loading),
            create(:pm_snapshot_year, state: :missing, next_retry_at: Time.current)
          ]
          create(:pm_snapshot_year, state: :missing, next_retry_at: 1.second.from_now)
          create(:pm_snapshot_year, state: :done)
          create(:pm_snapshot_year, state: :replaying)

          expect(described_class.due).to match_array(due)
        end
      end
    end
  end

  describe 'database' do
    it 'starts a new year as pending' do
      expect(described_class.new.state).to eq('pending')
    end

    it 'stores a snapshot_until after 2038' do
      snapshot_year.update!(snapshot_until: 2**32)

      expect(snapshot_year.reload.snapshot_until).to eq(2**32)
    end

    it 'allows one row per registry, data type and year', :aggregate_failures do
      snapshot_year.save!

      expect { create(:pm_snapshot_year, year: snapshot_year.year) }.to raise_error(ActiveRecord::RecordNotUnique)
      expect { create(:pm_snapshot_year, year: snapshot_year.year, purl_type: :pypi) }
        .to change { described_class.count }.by(1)
      expect { create(:pm_snapshot_year, year: snapshot_year.year, data_type: :advisories) }
        .to change { described_class.count }.by(1)
    end

    where(:year) { [1999, 10_000] }

    with_them do
      it 'rejects a year outside 2000 to 9999' do
        snapshot_year.save!

        expect { snapshot_year.update_column(:year, year) }
          .to raise_error(ActiveRecord::StatementInvalid, /check_pm_snapshot_years_year/)
      end
    end

    it 'rejects a negative chunk' do
      snapshot_year.save!

      expect { snapshot_year.update_column(:chunk, -1) }
        .to raise_error(ActiveRecord::StatementInvalid, /check_pm_snapshot_years_chunk/)
    end

    it 'rejects a shard count of zero' do
      snapshot_year.save!

      expect { snapshot_year.update_column(:shard_count, 0) }
        .to raise_error(ActiveRecord::StatementInvalid, /check_pm_snapshot_years_shard_count/)
    end
  end
end
