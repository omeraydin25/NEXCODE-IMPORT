# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::ToolAccessPolicyType, feature_category: :duo_agent_platform do
  subject(:fields) { described_class.fields }

  it 'includes the expected fields' do
    expect(described_class).to have_graphql_fields(:allow, :ask, :deny, :ceiling, :promote, :first_party_tools)
  end

  it 'exposes the tool lists as non-null string lists' do
    %w[allow ask deny].each do |field_name|
      expect(fields[field_name].type.to_type_signature).to eq('[String!]!')
    end
  end

  it 'exposes ceiling, promote and firstPartyTools as nullable' do
    expect(fields['ceiling']).to have_nullable_graphql_type(GraphQL::Types::Boolean)
    expect(fields['promote'].type.to_type_signature).to eq('[String!]')
    expect(fields['firstPartyTools'].type.to_type_signature).to eq('[DuoWorkflowFirstPartyToolPermission!]')
  end

  it 'includes the expected scopes' do
    %w[allow ask deny ceiling promote firstPartyTools].each do |field_name|
      expect(fields[field_name]).to include_graphql_scopes(:api, :read_api, :ai_features, :ai_workflows)
    end
  end
end
