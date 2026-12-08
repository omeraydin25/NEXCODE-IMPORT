# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['PackageDependencyLink'] do
  include GraphqlHelpers

  it 'includes package file fields' do
    expected_fields = %w[
      id dependency_type dependency metadata
    ]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'metadata' do
    let_it_be(:dependency_link) { create(:packages_dependency_link, :rubygems) }
    let_it_be(:user) { create(:user, developer_of: dependency_link.package.project) }

    subject(:metadata) { resolve_field(:metadata, dependency_link, current_user: user) }

    it 'returns nil for a RubyGems link without querying NuGet metadata' do
      queries = ActiveRecord::QueryRecorder.new(skip_cached: false) { metadata }

      expect(metadata).to be_nil
      expect(queries.log.grep(/packages_nuget_dependency_link_metadata/)).to be_empty
    end
  end
end
