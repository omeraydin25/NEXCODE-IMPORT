# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::SubagentType, feature_category: :duo_agent_platform do
  subject(:fields) { described_class.fields }

  it { expect(described_class.graphql_name).to eq('DuoWorkflowSubagent') }

  it 'includes the expected fields' do
    expect(described_class).to have_graphql_fields(:name, :description, :tools)
  end

  it 'exposes the tools as a list of names' do
    expect(fields['tools'].type.to_type_signature).to eq('[String!]!')
  end

  it 'includes the expected scopes' do
    %w[name description tools].each do |field_name|
      expect(fields[field_name].instance_variable_get(:@scopes))
        .to include(:api, :read_api, :ai_features, :ai_workflows)
    end
  end
end
