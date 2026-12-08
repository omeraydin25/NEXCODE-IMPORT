# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::ArtifactRegistry::FilteredVersionsResolver, feature_category: :artifact_registry do
  it 'takes the versions filters, search included, beside the sort' do
    expect(described_class.arguments.keys).to contain_exactly('createdAfter', 'createdBefore', 'search', 'sort')
  end

  it 'keeps the versions list budget of 20 resolutions per operation' do
    expect(described_class.extensions).to include({ ::Gitlab::Graphql::Limit::FieldCallCount => { limit: 20 } })
  end
end
