# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::Ai::DuoWorkflows::WorkflowDropReasonEnum, feature_category: :duo_agent_platform do
  it { expect(described_class.graphql_name).to eq('DuoWorkflowDropReason') }

  it 'exposes every drop reason defined on the model' do
    expect(described_class.values.values.map(&:value))
      .to match_array(::Ai::DuoWorkflows::Workflow::DROP_REASONS)
  end
end
