# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['DuoWorkflowAgentSessionAction'], feature_category: :duo_agent_platform do
  it 'exposes every action that SystemNotes::AgentsService returns' do
    expect(described_class.values.values.map(&:value))
      .to match_array(::SystemNotes::AgentsService::SESSION_ACTIONS.values)
  end
end
