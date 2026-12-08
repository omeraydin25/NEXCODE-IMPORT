# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryDebianPackageDetails'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryDebianPackageDetails') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes every Debian list-element field, including the versions connection' do
    is_expected.to have_graphql_fields(:id, :name, :versions_count, :last_downloaded_at, :versions)
  end

  it 'is a distinct schema type from the Debian list element, sharing no interface with it',
    :aggregate_failures do
    expect(described_class).not_to eq(GitlabSchema.types['ArtifactRegistryDebianPackage'])
    expect(described_class.interfaces).to be_empty
  end
end
