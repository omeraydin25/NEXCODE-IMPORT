# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::WorkflowFailureCategoryEnum, feature_category: :duo_agent_platform do
  it { expect(described_class.graphql_name).to eq('DuoWorkflowFailureCategory') }

  it 'exposes the four failure categories' do
    expect(described_class.values.values.map(&:value))
      .to match_array(%w[user_fixable transient stopped_part_way unknown])
  end
end
