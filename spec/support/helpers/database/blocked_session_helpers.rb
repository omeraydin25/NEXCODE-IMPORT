# frozen_string_literal: true

module Database
  module BlockedSessionHelpers
    def backend_pid
      ApplicationRecord.connection.select_value('SELECT pg_backend_pid()')
    end

    def take_state_propagation_lock(root)
      lock_key = ApplicationRecord.connection.quote("namespace_state_propagation:#{root.id}")

      ApplicationRecord.connection.execute("SELECT pg_advisory_xact_lock(hashtextextended(#{lock_key}, 0))")
    end

    def wait_until_a_session_is_blocked_by(pid)
      Timeout.timeout(10) do
        sleep 0.01 until ApplicationRecord.connection.select_value(<<~SQL).present?
          SELECT 1 FROM pg_stat_activity WHERE pg_blocking_pids(pid) @> ARRAY[#{pid.to_i}] LIMIT 1
        SQL
      end
    end
  end
end
