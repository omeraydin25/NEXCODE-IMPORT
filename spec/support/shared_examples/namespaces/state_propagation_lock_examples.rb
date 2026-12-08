# frozen_string_literal: true

# Needs real concurrent connections, so the including group must use the :delete strategy.
# Requires `hierarchy_namespace` (root whose lock is held), `locked_namespace` (row the transition updates),
# and `transition`, a lambda returning true on success that resolves every `let` it needs before it is returned.
RSpec.shared_examples 'takes the state propagation lock just before commit' do
  include Database::BlockedSessionHelpers

  def row_locked?(namespace)
    Namespace.transaction { Namespace.id_in(namespace.id).lock('FOR UPDATE NOWAIT').to_a }
    false
  rescue ActiveRecord::LockWaitTimeout
    true
  end

  it 'does its row work first and inserts its outbox record only after taking the lock' do
    held = Queue.new
    release = Queue.new
    hierarchy = hierarchy_namespace
    namespace = locked_namespace
    perform = transition
    existing_record_ids = Namespaces::StatePropagation.pluck(:id)

    holder = Thread.new do
      ApplicationRecord.transaction do
        take_state_propagation_lock(hierarchy)
        held << backend_pid
        release.pop(timeout: 10)
        ApplicationRecord.connection.select_value("SELECT nextval('namespace_state_propagations_id_seq')")
      end
    end
    holder_pid = held.pop(timeout: 10)
    raise 'the hierarchy lock was not taken' unless holder_pid

    waiter = Thread.new { perform.call }
    wait_until_a_session_is_blocked_by(holder_pid)

    expect(row_locked?(namespace)).to be(true)

    release << true
    id_taken_by_holder = holder.value

    expect(waiter.value).to be(true)
    expect(Namespaces::StatePropagation.where.not(id: existing_record_ids).pluck(:id))
      .to be_present.and all(be > id_taken_by_holder)
  ensure
    release << true
    [holder, waiter].compact.each { |thread| thread.join(10) }
  end
end
