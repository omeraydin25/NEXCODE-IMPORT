# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::Catalog::TriggerConditionsInputType, feature_category: :dap_triggers do
  it 'has an argument for every event type except security_policy and the webhook event types' do
    expected = ::Ai::FlowTrigger::EVENT_TYPES.keys - [:security_policy] - ::Ai::FlowTrigger::WEBHOOK_EVENT_TYPES

    expect(described_class.arguments.keys).to match_array(expected.map { |type| type.to_s.camelize(:lower) })
  end
end
