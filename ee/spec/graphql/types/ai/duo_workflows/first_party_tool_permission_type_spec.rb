# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::FirstPartyToolPermissionType, feature_category: :duo_agent_platform do
  subject(:fields) { described_class.fields }

  it 'includes the expected fields' do
    expect(described_class).to have_graphql_fields(:name, :permission)
  end

  it 'reuses the tool rule permission enum' do
    expect(fields['permission'].type.to_type_signature).to eq('AiToolPermission!')
  end

  it 'includes the expected scopes' do
    %w[name permission].each do |field_name|
      expect(fields[field_name]).to include_graphql_scopes(:api, :read_api, :ai_features, :ai_workflows)
    end
  end
end
