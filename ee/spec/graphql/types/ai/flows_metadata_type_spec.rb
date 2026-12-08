# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::FlowsMetadataType, feature_category: :duo_agent_platform do
  include GraphqlHelpers

  it 'has the correct name' do
    expect(described_class.graphql_name).to eq('AiFlowsMetadata')
  end

  it 'has the expected fields' do
    expected_fields = %w[capabilities]
    expect(described_class.own_fields.size).to eq(expected_fields.size)
    expect(described_class).to include_graphql_fields(*expected_fields)
  end

  it 'checks read_flows_metadata on the capabilities field at each boundary of the type', :aggregate_failures do
    directives = described_class.fields['capabilities'].directives
      .select { |d| d.is_a?(Directives::Authz::GranularScope) }
      .map { |d| d.arguments.keyword_arguments }

    expect(directives.pluck(:permissions)).to all(eq(['read_flows_metadata']))
    expect(directives.map { |args| args.values_at(:boundary, :boundary_type) })
      .to match_array([%w[group group], %w[project project], %w[instance instance]])
  end
end
