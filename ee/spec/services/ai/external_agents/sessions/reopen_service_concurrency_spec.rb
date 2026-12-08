# frozen_string_literal: true

require 'spec_helper'

# Needs real concurrent connections, so it uses the :delete strategy and no let_it_be.
RSpec.describe Ai::ExternalAgents::Sessions::ReopenService, :delete, feature_category: :software_composition_analysis do
  let!(:project) { create(:project) }
  let!(:user) { create(:user, developer_of: project) }
  let(:finished_at) { Time.utc(2026, 11, 10, 9, 30, 0) }

  let!(:session) do
    create(:ai_governance_session, :external,
      namespace: project.project_namespace, project: project, user: user,
      source: :claude_code_glab, status: :finished, agent_type: 'claude-code',
      session_started_at: finished_at - 1.hour, session_finished_at: finished_at)
  end

  def new_service
    described_class.new(session: Ai::Governance::Session.find(session.id), event_times: [finished_at + 2.hours])
  end

  # @note Reads pg_locks, not pg_stat_activity, which a transaction reads from a snapshot.
  def blocking_another_connection?
    Ai::Governance::Session.connection.select_value(<<~SQL).present?
      SELECT 1 FROM pg_locks WHERE NOT granted AND pg_blocking_pids(pid) @> ARRAY[pg_backend_pid()] LIMIT 1
    SQL
  end

  it 'reopens the session once when two batches race on it' do
    allow(Ai::ExternalAgents::Sessions::AuditEventService).to receive(:new)
      .and_return(instance_double(Ai::ExternalAgents::Sessions::AuditEventService, execute: nil))
    first, second = Array.new(2) { new_service }
    second_batch = nil

    # The first reopen holds the row lock until the transaction commits, so the second waits on it
    # and then finds the session already running.
    Ai::Governance::Session.transaction do
      first.execute
      second_batch = Thread.new { Ai::Governance::Session.connection_pool.with_connection { second.execute } }
      Timeout.timeout(10) { sleep 0.01 while second_batch.alive? && !blocking_another_connection? }
      # Re-raises the thread's error if it failed.
      expect(second_batch.join(0)).to be_nil, 'the second batch finished without waiting on the first'
    end

    expect(second_batch.join(10)).to eq(second_batch)
    expect(Ai::ExternalAgents::Sessions::AuditEventService).to have_received(:new).once
    expect(session.reload).to have_attributes(status: 'running', session_finished_at: nil)
  ensure
    second_batch&.join(10)
  end
end
