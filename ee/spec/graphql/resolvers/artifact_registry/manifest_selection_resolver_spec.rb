# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::ArtifactRegistry::ManifestSelectionResolver, feature_category: :artifact_registry do
  # Static declarations only. Reads, paging, filter checks, the per-request limit, the flag and error
  # mapping are exercised in ee/spec/lib/artifact_registry/client_spec.rb (#manifests_selection) and
  # ee/spec/requests/api/graphql/organizations/artifact_registry_manifest_selection_spec.rb.

  it 'returns the nullable manifest selection type', :aggregate_failures do
    expect(described_class.type.graphql_name).to eq('ArtifactRegistryManifestSelection')
    expect(described_class.type.non_null?).to be(false)
  end

  it 'charges for the rows it can return: ten times the cost of the fields selected under it' do
    expect(described_class.resolver_complexity({}, child_complexity: 7)).to eq(71)
  end

  it 'takes the date filters, no search, referrers and the manifests sort', :aggregate_failures do
    expect(described_class.arguments.keys)
      .to contain_exactly('createdAfter', 'createdBefore', 'includeReferrers', 'sort')
    expect(described_class.arguments['sort'].default_value)
      .to eq(::Resolvers::ArtifactRegistry::ManifestsResolver::DEFAULT_SORT)
    expect(described_class.arguments['includeReferrers'].default_value).to be(false)
  end
end
