# frozen_string_literal: true

module Security
  module DependencyFirewall
    module EnforcementPeriods
      class SyncWorker
        include ApplicationWorker
        include Gitlab::ExclusiveLeaseHelpers

        data_consistency :sticky
        feature_category :dependency_firewall
        idempotent!
        deduplicate :until_executed, if_deduplicated: :reschedule_once
        concurrency_limit -> { 5 }
        urgency :low
        defer_on_database_health_signal :gitlab_sec, [:dependency_firewall_enforcement_periods]

        LOCK_TTL = 10.seconds
        LOCK_RETRIES = 2
        LOCK_SLEEP = 0.1.seconds
        RETRY_IN_IF_LOCKED = 10.seconds

        # @param group_id [Integer]
        # @param user_id [Integer, nil]
        # @return [void]
        def perform(group_id, user_id)
          group = Group.find_by_id(group_id)
          return unless group

          # Serializes syncs per group, so each sync reads the setting the database holds
          # rather than racing another sync's read and write.
          in_lock(lock_key(group_id), ttl: LOCK_TTL, retries: LOCK_RETRIES, sleep_sec: LOCK_SLEEP) do
            SyncService.new(group, changed_by: User.find_by_id(user_id)).execute
          end

          nil
        rescue Gitlab::ExclusiveLeaseHelpers::FailedToObtainLockError
          self.class.perform_in(RETRY_IN_IF_LOCKED, group_id, user_id)
          nil
        end

        private

        # @param group_id [Integer]
        # @return [String]
        def lock_key(group_id)
          "dependency_firewall_enforcement_period:#{group_id}"
        end
      end
    end
  end
end
