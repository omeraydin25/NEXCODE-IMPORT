# frozen_string_literal: true

module Security
  # One row per period in which a top-level group's dependency firewall enforces or monitors.
  # The row with no ended_at is the current period.
  class DependencyFirewallEnforcementPeriod < ::SecApplicationRecord
    enum :state, { enforcing: 0, monitoring: 1 }
    enum :reason, { toggle_off: 0, trial_ended: 1, credits_exhausted: 2 }

    validates :namespace_id, :state, :started_at, presence: true
    validates :reason, presence: true, if: :monitoring?
    validates :reason, absence: true, if: :enforcing?

    STATE_FOR_MODE = { enforce: 'enforcing', monitor: 'monitoring' }.freeze

    def self.state_for_mode(mode)
      STATE_FOR_MODE.fetch(mode)
    end

    # @note FOR UPDATE makes the load balancer read the primary, so a sync never sees a stale open period.
    # @param namespace_id [Integer]
    # @return [Security::DependencyFirewallEnforcementPeriod, nil]
    def self.lock_current_for_namespace(namespace_id)
      lock.find_by(namespace_id: namespace_id, ended_at: nil)
    end

    def self.current_for_namespaces(namespace_ids)
      where(namespace_id: namespace_ids, ended_at: nil)
    end

    # @param namespace_id [Integer]
    # @return [Boolean]
    def self.any_for_namespace?(namespace_id)
      exists?(namespace_id: namespace_id)
    end
  end
end
