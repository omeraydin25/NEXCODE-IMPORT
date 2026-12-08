# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Governance::SessionUsageType, feature_category: :compliance_management do
  specify { expect(described_class.graphql_name).to eq('AiGovernanceSessionUsage') }

  it 'has the expected fields' do
    expect(described_class).to have_graphql_fields(:status, :unavailable_reason, :credits, :primary_model, :updated_at)
  end

  it 'types status as non-null' do
    expect(described_class.fields['status'].type.to_type_signature).to eq('AiGovernanceSessionUsageStatus!')
  end
end
