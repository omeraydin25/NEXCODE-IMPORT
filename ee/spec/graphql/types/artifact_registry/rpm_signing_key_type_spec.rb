# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryRpmSigningKey'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryRpmSigningKey') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes the identifier, name, algorithm, fingerprint, public key, default flag, and repository count' do
    is_expected.to have_graphql_fields(:id, :name, :algorithm, :fingerprint, :public_key, :default, :repositories_count)
  end

  it 'renders every field as non-null', :aggregate_failures do
    %w[id name algorithm fingerprint publicKey default repositoriesCount].each do |field_name|
      expect(described_class.fields[field_name].type).to be_non_null
    end
  end

  it 'renders the algorithm through the algorithm enum' do
    expect(described_class.fields['algorithm'].type.unwrap.graphql_name).to eq('ArtifactRegistryRpmSigningKeyAlgorithm')
  end
end
