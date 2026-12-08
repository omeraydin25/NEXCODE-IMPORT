# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Governance::SessionTriggerEventTypeEnum, feature_category: :compliance_management do
  specify { expect(described_class.graphql_name).to eq('AiGovernanceSessionTriggerEventType') }

  it 'exposes a symbol value for every flow trigger event type, plus NONE' do
    expected = ::Ai::FlowTrigger::EVENT_TYPES.keys.to_h do |event_type|
      [event_type.to_s.upcase, have_attributes(value: event_type)]
    end

    expect(described_class.values).to match(expected.merge('NONE' => have_attributes(value: :none)))
  end

  it 'marks only SCHEDULED and SECURITY_POLICY as experiments', :aggregate_failures do
    experimental = %w[SCHEDULED SECURITY_POLICY]

    expect(described_class.values.slice(*experimental).values.map(&:deprecation)).to all(be_experiment)
    expect(described_class.values.except(*experimental).values.map(&:deprecation)).to all(be_nil)
  end
end
