# frozen_string_literal: true

require 'spec_helper'

# Needs real concurrent connections, so it uses the :delete strategy and no let_it_be.
RSpec.describe Ai::DuoWorkflows::CreateCheckpointService, :delete, feature_category: :duo_agent_platform do
  let!(:workflow) { create(:duo_workflows_workflow, incremental_checkpoints_enabled: true) }
  let!(:message) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }

  let(:params) do
    { thread_ts: Gitlab::Utils.uuid_v7, parent_ts: Gitlab::Utils.uuid_v7, checkpoint: { 'v' => 1 },
      metadata: { 'step' => 1 }, consumed_message_ids: [message.correlation_id] }
  end

  before do
    allow(GraphqlTriggers).to receive(:workflow_events_updated)
  end

  def wait_until_a_session_is_blocked_by(pid)
    Timeout.timeout(10) do
      sleep 0.01 until ApplicationRecord.connection.select_value(<<~SQL).present?
        SELECT 1 FROM pg_stat_activity WHERE pg_blocking_pids(pid) @> ARRAY[#{pid.to_i}] LIMIT 1
      SQL
    end
  end

  # Without the row lock the save reads the message as queued and stores its checkpoint.
  it 'waits for a transaction that returns the message and then refuses the save', :aggregate_failures do
    returned = Queue.new
    release = Queue.new

    returner = Thread.new do
      ApplicationRecord.transaction do
        message.update!(event_status: :returned)
        returned << ApplicationRecord.connection.select_value('SELECT pg_backend_pid()')
        release.pop(timeout: 10)
      end
    end
    returner_pid = returned.pop(timeout: 10)
    raise 'the message was not returned' unless returner_pid

    service = described_class.new(workflow: workflow, params: params)
    save = Thread.new { service.execute }
    wait_until_a_session_is_blocked_by(returner_pid)
    release << true
    returner.join(10)

    expect(save.value.http_status).to eq(:conflict)
    expect(message.reload).to be_returned
    expect(workflow.checkpoint_headers).to be_empty
  ensure
    release << true
    [returner, save].compact.each { |thread| thread.join(10) }
  end

  it 'answers service unavailable and stores nothing when it cannot lock the message in time', :aggregate_failures do
    locked = Queue.new
    release = Queue.new

    holder = Thread.new do
      ApplicationRecord.transaction do
        message.lock!
        locked << true
        release.pop(timeout: 10)
      end
    end
    raise 'the message was not locked' unless locked.pop(timeout: 10)

    service = described_class.new(workflow: workflow, params: params)
    save = Thread.new do
      ApplicationRecord.connection.execute("SET lock_timeout TO '100ms'")
      service.execute
    ensure
      ApplicationRecord.connection.execute('RESET lock_timeout')
    end
    result = save.value

    expect(result.http_status).to eq(:service_unavailable)
    expect(result.message).to eq('The checkpoint was not stored because the database was busy. Try again.')
    expect(message.reload).to be_queued
    expect(workflow.checkpoint_headers).to be_empty
  ensure
    release << true
    [holder, save].compact.each { |thread| thread.join(10) }
  end
end
