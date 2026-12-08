# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Usage::Metrics::Instrumentations::CountExternalAgentAuditEventsByAgentTypeMetric,
  feature_category: :ai_governance do
  let_it_be(:project) { create(:project) }
  let_it_be(:empty_counts) { { 'claude-code' => 0, 'opencode' => 0, 'cursor' => 0, 'codex' => 0 } }

  let_it_be(:claude_session) { create_session(source: :claude_code_glab, agent_type: 'claude-code') }
  let_it_be(:opencode_session) { create_session(source: :claude_code_glab, agent_type: 'opencode') }
  let_it_be(:duo_session) { create(:ai_governance_session, project: project, agent_type: 'claude-code') }
  let_it_be(:compliance_api_session) { create_session(agent_type: nil) }

  def create_session(**attrs)
    create(:ai_governance_session, :external, project: project, **attrs)
  end

  def create_event(session, created_at: 5.days.ago)
    create(:audit_events_ai_audit_event, target_project: project, workflow_id: session.workflow_id,
      ai_governance_session_id: session.id, created_at: created_at)
  end

  context 'with events from external agent and Duo Agent Platform sessions' do
    before do
      create_event(claude_session)
      create_event(claude_session)
      create_event(opencode_session, created_at: 40.days.ago)
      create_event(duo_session)
      create_event(compliance_api_session)
      create(:audit_events_ai_audit_event, target_project: project)
    end

    it_behaves_like 'a correct instrumented metric value', { time_frame: 'all', data_source: 'database' } do
      let(:expected_value) { empty_counts.merge('claude-code' => 2, 'opencode' => 1) }
    end

    # The 28d frame uses the Service Ping monthly window (30.days.ago..2.days.ago).
    it_behaves_like 'a correct instrumented metric value', { time_frame: '28d', data_source: 'database' } do
      let(:expected_value) { empty_counts.merge('claude-code' => 2) }
    end
  end

  context 'when no audit events exist' do
    it_behaves_like 'a correct instrumented metric value', { time_frame: 'all', data_source: 'database' } do
      let(:expected_value) { empty_counts }
    end
  end

  context 'when the batched grouped count fails' do
    before do
      allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
      allow(Gitlab::Database::BatchCount).to receive(:batch_count)
        .and_raise(ActiveRecord::QueryCanceled, 'statement timeout')
    end

    it 'returns the -1 fallback for the whole metric' do
      expect(described_class.new(time_frame: 'all').value).to eq(-1)
    end
  end
end
