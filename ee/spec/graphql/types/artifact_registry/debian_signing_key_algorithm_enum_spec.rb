# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryDebianSigningKeyAlgorithm'], feature_category: :artifact_registry do
  it 'maps each value to the algorithm Artifact Registry names' do
    expect(described_class.values.transform_values(&:value)).to eq('RSA3072' => 'rsa3072', 'RSA4096' => 'rsa4096')
  end

  it 'covers exactly the algorithms the client accepts' do
    expect(described_class.values.values.map(&:value))
      .to match_array(ArtifactRegistry::Resources::DebianSigningKeys::ALGORITHMS)
  end
end
