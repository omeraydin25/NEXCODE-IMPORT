# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Catalog::McpToolType, feature_category: :ai_catalog_curation do
  it 'has the correct name' do
    expect(described_class.graphql_name).to eq('AiCatalogMcpTool')
  end

  it 'has the expected fields' do
    expected_fields = %w[
      beta
      description
      icons
      name
      title
    ]

    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'granular token boundaries' do
    let(:directives) { described_class.directives.select { |d| d.is_a?(::Directives::Authz::GranularScope) } }

    it 'accepts the user as boundary, like the built-in tools', :aggregate_failures do
      expect(directives.map { |d| d.arguments[:boundary_type] }).to contain_exactly('user')
      expect(directives.map { |d| d.arguments[:permissions] }).to all(eq(%w[read_ai_catalog_item]))
    end
  end
end
