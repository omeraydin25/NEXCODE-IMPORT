# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryMavenPackageDetails'], feature_category: :artifact_registry do
  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryMavenPackageDetails') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes every Maven list-element field, the versions connection, and the matching versions count' do
    is_expected.to have_graphql_fields(
      :id, :group_id, :artifact_id, :last_downloaded_at, :versions, :matching_versions_count, :version_selection
    )
  end

  it 'keeps the version selection off the Maven list element, where it would read per row' do
    expect(GitlabSchema.types['ArtifactRegistryMavenPackage'].fields).not_to have_key('versionSelection')
  end

  it 'charges the version selection for the rows it can return' do
    expect(described_class.fields['versionSelection'].complexity.call(nil, {}, 7)).to eq(78)
  end

  # Being an unrelated type from the list element is what makes a child connection unnameable
  # under the packages connection, so it is asserted rather than left to a reader.
  it 'is a distinct schema type from the Maven list element, sharing no interface with it',
    :aggregate_failures do
    expect(described_class).not_to eq(GitlabSchema.types['ArtifactRegistryMavenPackage'])
    expect(described_class.interfaces).to be_empty
  end

  describe 'the matching versions count' do
    let(:field) { described_class.fields['matchingVersionsCount'] }

    it 'is a nullable list count taking the versions filters, and is absent from the list element',
      :aggregate_failures do
      expect(field.type.unwrap.graphql_name).to eq('ArtifactRegistryListCount')
      expect(field.type).to be_nullable
      expect(field.arguments.keys).to contain_exactly('createdAfter', 'createdBefore', 'search')
      expect(field.resolver).to eq(::Resolvers::ArtifactRegistry::MatchingVersionsCountResolver)
      expect(GitlabSchema.types['ArtifactRegistryMavenPackage'].fields).not_to have_key('matchingVersionsCount')
    end
  end
end
