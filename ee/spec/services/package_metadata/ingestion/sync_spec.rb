# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PackageMetadata::Ingestion::Sync, feature_category: :software_composition_analysis do
  let(:sync_service) { PackageMetadata::PackageVersionSyncService }
  let(:lease) { instance_double(Gitlab::ExclusiveLease) }

  describe '.execute' do
    it 'runs the package versions sync with the lease', :aggregate_failures do
      expect(sync_service).to receive(:execute).with(lease: lease).and_return(:result)

      expect(described_class.execute(data_type: 'package_versions', lease: lease)).to be_nil
    end

    it 'raises for a data type that does not route through the entry point' do
      expect { described_class.execute(data_type: 'licenses', lease: lease) }
        .to raise_error(described_class::UnknownDataTypeError, 'Unknown PMDB data type: licenses')
    end
  end

  describe '.lease_timeout' do
    it 'returns the lease length of the package versions sync' do
      allow(sync_service).to receive(:max_lease_length).and_return(17.minutes)

      expect(described_class.lease_timeout('package_versions')).to eq(17.minutes)
    end

    it 'raises for a data type that does not route through the entry point' do
      expect { described_class.lease_timeout('advisories') }
        .to raise_error(described_class::UnknownDataTypeError, 'Unknown PMDB data type: advisories')
    end
  end
end
