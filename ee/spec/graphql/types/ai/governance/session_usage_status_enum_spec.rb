# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Governance::SessionUsageStatusEnum, feature_category: :compliance_management do
  specify { expect(described_class.graphql_name).to eq('AiGovernanceSessionUsageStatus') }

  it 'exposes the expected values' do
    expect(described_class.values).to match(
      'AVAILABLE' => have_attributes(value: :available),
      'PENDING' => have_attributes(value: :pending),
      'UNAVAILABLE' => have_attributes(value: :unavailable)
    )
  end
end
