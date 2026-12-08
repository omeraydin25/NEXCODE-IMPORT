# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryRpmPackageDetails'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryRpmPackageDetails') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes every RPM list-element field, including the versions connection' do
    is_expected.to have_graphql_fields(:id, :name, :versions_count, :last_downloaded_at, :versions)
  end

  it 'is a distinct schema type from the RPM list element, sharing no interface with it',
    :aggregate_failures do
    expect(described_class).not_to eq(GitlabSchema.types['ArtifactRegistryRpmPackage'])
    expect(described_class.interfaces).to be_empty
  end
end
