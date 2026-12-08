# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::RiskAssessment::Definition, feature_category: :dap_code_review do
  subject(:flow) { Ai::Catalog::FoundationalFlow.risk_assessment_v1 }

  it 'is gated by its own feature flag and feature setting', :aggregate_failures do
    expect(flow.feature_flag).to eq('duo_mr_risk_assessment')
    expect(flow.ai_feature).to eq('risk_assessment')
  end

  describe '#default_trigger_filter' do
    it 'provisions triggers that run on created and pushed merge requests only' do
      expect(flow.default_trigger_filter).to eq(
        'merge_request' => { 'rules' => [{ 'field' => 'action', 'operator' => 'in', 'value' => %w[created pushed] }] }
      )
    end

    it 'is a filter that a merge request trigger accepts' do
      flow_trigger = Ai::FlowTrigger.new(event_types: flow.triggers, filter: flow.default_trigger_filter)
      flow_trigger.validate

      expect(flow_trigger.errors[:filter]).to be_empty
    end
  end

  describe '#triggers' do
    it 'runs on merge request events only' do
      expect(flow.triggers).to contain_exactly(::Ai::FlowTrigger::EVENT_TYPES[:merge_request])
    end
  end

  describe '#supported_resource_types' do
    it 'accepts merge requests only' do
      expect(flow.supported_resource_types).to eq([::MergeRequest])
    end
  end

  it 'grants only the GitLab privileges its flow config needs' do
    expect(flow.agent_privileges).to eq([
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB,
      ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
    ])
  end

  it 'needs no repository clone, because it reads the merge request through the API' do
    expect(flow.coding_environment).to eq('none')
  end

  it 'sends the areas as additional context' do
    expect(flow.additional_context_resolver).to eq(Ai::Catalog::FoundationalFlow::RiskAssessment::Context)
  end

  it 'skips the run when no area applies' do
    expect(flow.run_eligibility_resolver).to eq(Ai::Catalog::FoundationalFlow::RiskAssessment::RunEligibility)
  end

  describe '#resolve_flow_version_for' do
    let_it_be(:project) { create(:project) }

    subject(:resolved) { flow.resolve_flow_version_for(container: project, user: nil) }

    it 'uses flow version 1.0.0' do
      expect(resolved).to eq(
        flow_config_id: 'risk_assessment',
        flow_config_schema_version: 'v1',
        flow_version: '1.0.0'
      )
    end
  end
end
