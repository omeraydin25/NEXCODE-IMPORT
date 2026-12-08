# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Usage::Metrics::Instrumentations::CountExternalAgentAuditEventsByAgentTypeClickhouseMetric,
  feature_category: :ai_governance do
  let(:empty_counts) { { 'claude-code' => 0, 'opencode' => 0, 'cursor' => 0, 'codex' => 0 } }

  before do
    allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(true)
  end

  def insert_sessions(rows)
    rows.each do |row|
      ClickHouse::Client.execute(<<~SQL, :main)
        INSERT INTO siphon_ai_governance_sessions
          (id, namespace_id, user_id, created_at, updated_at, session_started_at, source, agent_type, traversal_path,
           _siphon_replicated_at, _siphon_deleted)
        VALUES
          (#{row[:id]}, 1, 1, '2026-01-01', '2026-01-01', '2026-01-01', #{row.fetch(:source, 2)},
           #{row[:agent_type] ? "'#{row[:agent_type]}'" : 'NULL'}, '#{row.fetch(:path, '1/2/')}',
           '#{row.fetch(:replicated_at, '2026-01-01 00:00:00')}', #{row.fetch(:deleted, false)})
      SQL
    end
  end

  def insert_events(rows)
    clickhouse_fixture(:ai_audit_events, rows.map do |row|
      { id: SecureRandom.uuid, event_name: 'ai_tool_invoked', created_at: 1.day.ago, workflow_id: 0,
        ai_governance_session_id: 0 }.merge(row)
    end)
  end

  describe '#available?' do
    it 'is available only when ClickHouse analytics is globally enabled', :aggregate_failures do
      expect(described_class.new(time_frame: 'all').available?).to be(true)

      allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
      expect(described_class.new(time_frame: 'all').available?).to be(false)
    end
  end

  context 'with events from external agent and Duo Agent Platform sessions', :click_house do
    let(:resent_id) { SecureRandom.uuid }

    before do
      insert_sessions([
        { id: 1, agent_type: 'claude-code' },
        { id: 2, agent_type: 'opencode' },
        { id: 3, agent_type: 'claude-code', source: 0 },
        # The latest replicated version wins, whatever the insert order.
        { id: 4, agent_type: 'codex', replicated_at: '2026-02-01 00:00:00' },
        { id: 4, agent_type: 'claude-code' },
        { id: 5, agent_type: 'claude-code' },
        { id: 5, agent_type: 'claude-code', replicated_at: '2026-02-01 00:00:00', deleted: true },
        { id: 6, agent_type: 'other' },
        # Moved: the correction tombstone under the old path is newer and holds only the key columns.
        { id: 7, agent_type: 'cursor', path: '1/2/3/' },
        { id: 7, agent_type: nil, source: 0, path: '1/2/', replicated_at: '2026-02-01 00:00:00', deleted: true }
      ])

      insert_events([
        { ai_governance_session_id: 1 },
        { ai_governance_session_id: 1, id: resent_id },
        { ai_governance_session_id: 1, id: resent_id },
        { ai_governance_session_id: 2, created_at: 40.days.ago },
        { ai_governance_session_id: 3 },
        { ai_governance_session_id: 4 },
        { ai_governance_session_id: 5 },
        { ai_governance_session_id: 6 },
        { ai_governance_session_id: 7 },
        { workflow_id: 99 }
      ])
    end

    it_behaves_like 'a correct instrumented metric value', { time_frame: 'all', data_source: 'clickhouse' } do
      let(:expected_value) { empty_counts.merge('claude-code' => 2, 'opencode' => 1, 'codex' => 1, 'cursor' => 1) }
    end

    it_behaves_like 'a correct instrumented metric value', { time_frame: '28d', data_source: 'clickhouse' } do
      let(:expected_value) { empty_counts.merge('claude-code' => 2, 'codex' => 1, 'cursor' => 1) }
    end
  end

  context 'when no audit events exist', :click_house do
    it 'returns all agent types with zero counts' do
      expect(described_class.new(time_frame: 'all').value).to eq(empty_counts)
    end
  end

  context 'when ClickHouse returns counts for some agent types' do
    before do
      allow(ClickHouse::Client).to receive(:select)
        .and_return([{ 'agent_type' => 'claude-code', 'c' => 3 }, { 'agent_type' => 'codex', 'c' => 1 }])
    end

    it 'reports them and zero for the others' do
      expect(described_class.new(time_frame: 'all').value).to eq(empty_counts.merge('claude-code' => 3, 'codex' => 1))
    end
  end

  context 'when ClickHouse raises an error' do
    before do
      allow(Gitlab::ErrorTracking).to receive(:should_raise_for_dev?).and_return(false)
      allow(ClickHouse::Client).to receive(:select)
        .and_raise(ClickHouse::Client::DatabaseError, 'connection refused')
    end

    it 'returns the -1 fallback' do
      expect(described_class.new(time_frame: 'all').value).to eq(-1)
    end
  end

  context 'when ClickHouse analytics is not enabled' do
    before do
      allow(Gitlab::ClickHouse).to receive(:globally_enabled_for_analytics?).and_return(false)
    end

    it 'returns zero counts without querying ClickHouse' do
      expect(ClickHouse::Client).not_to receive(:select)

      expect(described_class.new(time_frame: 'all').value).to eq(empty_counts)
    end
  end
end
