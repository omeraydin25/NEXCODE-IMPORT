# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::JobArtifactRegistry, :geo, feature_category: :geo_replication do
  include EE::GeoHelpers

  let_it_be(:registry, freeze: true) { build(:geo_job_artifact_registry) }

  specify 'factory is valid' do
    expect(registry).to be_valid
  end

  include_examples 'a Geo framework registry'
  include_examples 'a Geo searchable registry'

  describe '.raw_state_values' do
    it 'returns the integer state value' do
      expect(described_class.raw_state_values(:synced)).to eq([Geo::ReplicableRegistry::STATE_VALUES[:synced]])
    end
  end
end
