# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Metrics::PackageMetadataV3SyncSlis, feature_category: :software_composition_analysis do
  describe '.initialize_slis!' do
    it 'initializes the ErrorRate SLI with one series per tracked data type' do
      expect(Gitlab::Metrics::Sli::ErrorRate).to receive(:initialize_sli).with(
        :package_metadata_v3_sync,
        [{ data_type: 'malware_advisories' }, { data_type: 'licenses' }, { data_type: 'advisories' }]
      )

      described_class.initialize_slis!
    end
  end

  describe '.record' do
    where(:error) { [true, false] }

    with_them do
      it 'increments the ErrorRate SLI for the data type' do
        expect(Gitlab::Metrics::Sli::ErrorRate[:package_metadata_v3_sync])
          .to receive(:increment).with(labels: { data_type: 'licenses' }, error: error)

        described_class.record(data_type: 'licenses', error: error)
      end
    end
  end

  # A data type the sync tracks but the SLI does not initialize would start without
  # its zero series, which increase() cannot see.
  it 'initializes every data type the v3 sync tracks' do
    expect(described_class::DATA_TYPES).to match_array(PackageMetadata::V3SyncService::TRACKED_DATA_TYPES)
  end

  it 'is enabled on Sidekiq, where the sync runs' do
    allow(Gitlab::Runtime).to receive(:sidekiq?).and_return(true)

    expect(Gitlab::Metrics::SliConfig.enabled_slis).to include(described_class)
  end
end
