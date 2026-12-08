# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Governance::SessionUsageUnavailableReasonEnum, feature_category: :compliance_management do
  specify { expect(described_class.graphql_name).to eq('AiGovernanceSessionUsageUnavailableReason') }

  it 'exposes the expected values' do
    expect(described_class.values).to match(
      'NOT_BILLED' => have_attributes(value: :not_billed),
      'ANALYTICS_OFF' => have_attributes(value: :analytics_off),
      'NO_RECENT_SYNC' => have_attributes(value: :no_recent_sync)
    )
  end
end
