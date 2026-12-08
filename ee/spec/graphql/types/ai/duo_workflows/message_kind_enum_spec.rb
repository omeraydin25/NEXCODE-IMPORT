# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['DuoMessageKind'], feature_category: :duo_agent_platform do
  it 'exposes the message kinds with their classifier values' do
    expect(described_class.values.transform_values(&:value)).to eq(
      'PROMPT' => 'prompt',
      'RESPONSE' => 'response',
      'STEP' => 'step',
      'TOOL' => 'tool',
      'UNKNOWN' => 'unknown'
    )
  end
end
