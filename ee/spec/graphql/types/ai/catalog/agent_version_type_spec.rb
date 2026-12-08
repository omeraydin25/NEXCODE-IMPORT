# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Catalog::AgentVersionType, feature_category: :ai_catalog_curation do
  it 'has the correct name' do
    expect(described_class.graphql_name).to eq('AiCatalogAgentVersion')
  end

  it 'implements the correct interface' do
    expect(described_class.interfaces).to include(Types::Ai::Catalog::VersionInterface)
  end

  it 'has the expected fields' do
    expected_fields = %w[
      system_prompt
      tools
      mcp_servers
      mcp_tools
      user_prompt
    ]

    expect(described_class.own_fields.size).to eq(expected_fields.size)
    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  describe 'mcp_tools field' do
    subject(:mcp_tools_field) { described_class.fields['mcpTools'] }

    it 'is a nullable list of non-null strings' do
      expect(mcp_tools_field.type.to_type_signature).to eq('[String!]')
    end
  end

  it { expect(described_class).to require_graphql_authorizations(:read_ai_catalog_item) }

  describe 'granular token boundaries' do
    let(:directives) { described_class.directives.select { |d| d.is_a?(::Directives::Authz::GranularScope) } }

    it 'accepts the user as boundary, like its item', :aggregate_failures do
      expect(directives.map { |d| d.arguments[:boundary_type] }).to contain_exactly('user')
      expect(directives.map { |d| d.arguments[:permissions] }).to all(eq(%w[read_ai_catalog_item]))
    end
  end
end
