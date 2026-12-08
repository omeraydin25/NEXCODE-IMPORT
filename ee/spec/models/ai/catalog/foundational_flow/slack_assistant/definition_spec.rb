# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::SlackAssistant::Definition, feature_category: :duo_agent_platform do
  subject(:flow) { Ai::Catalog::FoundationalFlow.slack_assistant_v1 }

  it 'is generally available' do
    expect(flow.feature_maturity).to eq('ga')
  end

  it 'pre-approves reads and flow starts, so only writes need approval', :aggregate_failures do
    expect(flow.agent_privileges).to eq([
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB,
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB,
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::START_FLOWS
    ])
    expect(flow.pre_approved_agent_privileges).to eq([
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB,
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::START_FLOWS
    ])
  end

  # The Duo Workflow Service drops an admin's `ask` rules for a flow that
  # cannot reach its user, so this has to be true for those rules to apply.
  it 'can pause to ask its user' do
    expect(flow.allow_agent_to_request_user).to be true
  end

  describe '#resolve_flow_version_for' do
    subject(:resolved) { flow.resolve_flow_version_for(container: build_stubbed(:group), user: user) }

    let(:user) { build_stubbed(:user) }
    let(:v1) { { flow_config_id: 'slack_assistant', flow_config_schema_version: 'v1', flow_version: '^1.0.0' } }

    context 'when slack_assistant_experimental is enabled for the user' do
      before do
        stub_feature_flags(slack_assistant_experimental: user)
      end

      it 'resolves to slack_assistant/experimental' do
        expect(resolved).to eq(
          flow_config_id: 'slack_assistant',
          flow_config_schema_version: 'experimental',
          flow_version: '1.0.0'
        )
      end
    end

    context 'when slack_assistant_experimental is disabled' do
      before do
        stub_feature_flags(slack_assistant_experimental: false)
      end

      it { is_expected.to eq(v1) }
    end

    context 'when slack_assistant_experimental is enabled for another user only' do
      before do
        stub_feature_flags(slack_assistant_experimental: build_stubbed(:user))
      end

      it { is_expected.to eq(v1) }
    end
  end
end
