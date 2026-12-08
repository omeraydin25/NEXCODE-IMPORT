# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PackageMetadata::AdvisorySyncStateEnum, feature_category: :software_composition_analysis do
  it { expect(described_class.graphql_name).to eq('PackageMetadataAdvisorySyncState') }

  it 'exposes the sync states' do
    expect(described_class.values.transform_values(&:value)).to eq(
      'DISABLED' => 'disabled',
      'SYNCING' => 'syncing',
      'READY' => 'ready'
    )
  end
end
