# frozen_string_literal: true

require 'spec_helper'

# Needs real concurrent connections, so it uses the :delete strategy and no let_it_be.
RSpec.describe Ai::DuoWorkflows::UpdateWorkflowStatusService, :delete, feature_category: :duo_agent_platform do
  let!(:workflow) { create(:duo_workflows_workflow, :running, incremental_checkpoints_enabled: true) }
  let!(:first) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }
  let!(:second) { create(:duo_workflows_event, :mailbox_message, workflow: workflow) }

  let(:ids) { [first.correlation_id, second.correlation_id] }

  before do
    allow(GraphqlTriggers).to receive(:workflow_events_updated)
  end

  def checkpoint_params
    { thread_ts: Gitlab::Utils.uuid_v7, parent_ts: Gitlab::Utils.uuid_v7, checkpoint: { 'v' => 1 },
      metadata: { 'step' => 1 }, consumed_message_ids: ids }
  end

  def save_checkpoint
    ::Ai::DuoWorkflows::CreateCheckpointService.new(workflow: ::Ai::DuoWorkflows::Workflow.find(workflow.id),
      params: checkpoint_params).execute
  end

  def stop_session(id = workflow.id)
    session = ::Ai::DuoWorkflows::Workflow.find(id)
    described_class.new(
      workflow: session, current_user: session.user, status_event: 'stop', skip_authorization: true
    ).execute
  end

  def wait_until_a_session_is_blocked_by(pid)
    Timeout.timeout(10) do
      sleep 0.01 until ApplicationRecord.connection.select_value(<<~SQL).present?
        SELECT 1 FROM pg_stat_activity WHERE pg_blocking_pids(pid) @> ARRAY[#{pid.to_i}] LIMIT 1
      SQL
    end
  end

  def statuses
    [first, second].map { |message| message.reload.event_status }
  end

  it 'lets a save that holds the messages finish first, and then leaves them consumed', :aggregate_failures do
    held = Queue.new
    release = Queue.new

    saver = Thread.new do
      ApplicationRecord.transaction do
        ::Ai::DuoWorkflows::Event.consume_mailbox_messages(workflow: workflow, message_ids: ids)
        held << ApplicationRecord.connection.select_value('SELECT pg_backend_pid()')
        release.pop(timeout: 10)
      end
    end
    saver_pid = held.pop(timeout: 10)
    raise 'the messages were not consumed' unless saver_pid

    stopper = Thread.new { stop_session }
    wait_until_a_session_is_blocked_by(saver_pid)
    release << true
    saver.join(10)

    expect(stopper.value).to be_success
    expect(workflow.reload).to be_stopped
    expect(statuses).to eq(%w[consumed consumed])
  ensure
    release << true
    [saver, stopper].compact.each { |thread| thread.join(10) }
  end

  def backend_blocked_by(pid)
    blocked = nil
    Timeout.timeout(10) do
      until blocked
        blocked = ApplicationRecord.connection.select_value(<<~SQL)
          SELECT pid FROM pg_stat_activity WHERE pg_blocking_pids(pid) @> ARRAY[#{pid.to_i}] LIMIT 1
        SQL
        sleep 0.01 unless blocked
      end
    end
    blocked
  end

  # The holder keeps the second message locked. The stop takes the first one and waits for the
  # second, so it is in progress with nothing committed. The save then waits for the stop.
  it 'makes a save wait for a stop in progress, and then refuses it', :aggregate_failures do
    held = Queue.new
    release = Queue.new

    holder = Thread.new do
      ApplicationRecord.transaction do
        second.lock!
        held << ApplicationRecord.connection.select_value('SELECT pg_backend_pid()')
        release.pop(timeout: 10)
      end
    end
    holder_pid = held.pop(timeout: 10)
    raise 'the message was not locked' unless holder_pid

    stopper = Thread.new { stop_session }
    stopper_pid = backend_blocked_by(holder_pid)
    save = Thread.new { save_checkpoint }
    wait_until_a_session_is_blocked_by(stopper_pid)
    release << true
    holder.join(10)

    expect(stopper.value).to be_success
    expect(save.value.http_status).to eq(:conflict)
    expect(statuses).to eq(%w[returned returned])
    expect(workflow.reload).to be_stopped
    expect(workflow.checkpoint_headers).to be_empty
  ensure
    release << true
    [holder, stopper, save].compact.each { |thread| thread.join(10) }
  end

  it 'answers service unavailable and leaves the session running when it cannot lock a message in time',
    :aggregate_failures do
    locked = Queue.new
    release = Queue.new

    holder = Thread.new do
      ApplicationRecord.transaction do
        first.lock!
        locked << true
        release.pop(timeout: 10)
      end
    end
    raise 'the message was not locked' unless locked.pop(timeout: 10)

    stopper = Thread.new do
      ApplicationRecord.connection.execute("SET lock_timeout TO '100ms'")
      stop_session
    ensure
      ApplicationRecord.connection.execute('RESET lock_timeout')
    end
    result = stopper.value

    expect(result).to be_error
    expect(result.reason).to eq(:service_unavailable)
    expect(workflow.reload).to be_running
    expect(statuses).to eq(%w[queued queued])
  ensure
    release << true
    [holder, stopper].compact.each { |thread| thread.join(10) }
  end

  [true, false].each do |incremental|
    mode = incremental ? 'incremental' : 'full'

    it "never deadlocks and never ends half way when a stop and a #{mode} save start together", :aggregate_failures do
      # The stop starts later each round so both sides win some; only the endings are asserted.
      delays = [0, 0.002, 0.004, 0.006, 0.008, 0.012, 0.016, 0.024]

      40.times do |round|
        session = create(:duo_workflows_workflow, :running, project: workflow.project, user: workflow.user,
          incremental_checkpoints_enabled: incremental)
        rows = create_list(:duo_workflows_event, 3, :mailbox_message, workflow: session)
        params = checkpoint_params.merge(consumed_message_ids: rows.map(&:correlation_id).reverse)
        go = Queue.new

        save = Thread.new do
          go.pop
          ::Ai::DuoWorkflows::CreateCheckpointService.new(
            workflow: ::Ai::DuoWorkflows::Workflow.find(session.id), params: params
          ).execute
        end
        stop = Thread.new do
          go.pop
          sleep(delays[round % delays.size])
          stop_session(session.id)
        end
        2.times { go << true }

        result = save.value
        stop_result = stop.value
        row_statuses = rows.map { |row| row.reload.event_status }.uniq
        stored = session.checkpoint_headers.count + session.checkpoints.count

        expect(stop_result).to be_success
        expect(session.reload).to be_stopped
        expect(row_statuses.size).to eq(1), "rows ended as #{row_statuses}"

        case row_statuses.first
        when 'consumed'
          expect(result).to be_success
          expect(stored).to eq(1)
        when 'returned'
          expect(result.http_status).to eq(:conflict)
          expect(stored).to eq(0)
        else
          raise "rows were left as #{row_statuses}, the save answered #{result.http_status.inspect}"
        end
      end
    end
  end
end
