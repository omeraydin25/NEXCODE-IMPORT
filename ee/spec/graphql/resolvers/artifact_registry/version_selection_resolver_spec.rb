# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::ArtifactRegistry::VersionSelectionResolver, feature_category: :artifact_registry do
  # Static declarations only. Reads, paging, filter checks, the per-request limit, the flag and error
  # mapping are exercised in ee/spec/lib/artifact_registry/client_spec.rb (#versions_selection) and
  # ee/spec/requests/api/graphql/organizations/artifact_registry_version_selection_spec.rb.

  it 'returns the nullable version selection type', :aggregate_failures do
    expect(described_class.type.graphql_name).to eq('ArtifactRegistryVersionSelection')
    expect(described_class.type.non_null?).to be(false)
  end

  it 'charges for the rows it can return: ten times the cost of the fields selected under it' do
    expect(described_class.resolver_complexity({}, child_complexity: 7)).to eq(71)
  end

  it 'takes the versions filters, search included, and the versions sort', :aggregate_failures do
    expect(described_class.arguments.keys).to contain_exactly('createdAfter', 'createdBefore', 'search', 'sort')
    expect(described_class.arguments['sort'].type).to eq(::Types::ArtifactRegistry::VersionSortEnum)
    expect(described_class.arguments['sort'].default_value)
      .to eq(::Resolvers::ArtifactRegistry::VersionsResolver::DEFAULT_SORT)
  end
end
