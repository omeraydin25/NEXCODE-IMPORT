# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::FlowTrigger::EventTypeEnum, feature_category: :dap_triggers do
  it 'exposes every event type except the webhook event types' do
    expected = ::Ai::FlowTrigger::EVENT_TYPES.keys - ::Ai::FlowTrigger::WEBHOOK_EVENT_TYPES

    expect(described_class.values.keys).to match_array(expected.map { |event_type| event_type.to_s.upcase })
  end
end
