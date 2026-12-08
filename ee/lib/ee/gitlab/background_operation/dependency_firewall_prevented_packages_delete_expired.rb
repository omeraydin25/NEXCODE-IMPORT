# frozen_string_literal: true

module EE
  module Gitlab
    module BackgroundOperation
      # Enforces the data retention policy for `dependency_firewall_prevented_packages`.
      # Batching is unscoped because no index leads with a timestamp, so each sub-batch filters.
      # See https://gitlab.com/gitlab-org/gitlab/-/work_items/629117.
      module DependencyFirewallPreventedPackagesDeleteExpired
        extend ::Gitlab::Utils::Override

        RETENTION_PERIOD = 90.days

        override :perform
        def perform
          cutoff = RETENTION_PERIOD.ago

          each_sub_batch do |sub_batch|
            # The timestamp filter stays on the outer DELETE so PostgreSQL re-checks it after waiting
            # on a concurrent upsert and keeps a row that was just blocked or warned again.
            # GREATEST ignores NULLs, and a CHECK constraint guarantees one timestamp is set.
            # rubocop:disable CodeReuse/ActiveRecord -- Bulk delete on the batch relation
            sub_batch.klass
              .where(id: sub_batch.select(:id))
              .where('GREATEST(last_blocked_at, last_warned_at) < ?', cutoff)
              .delete_all
            # rubocop:enable CodeReuse/ActiveRecord
          end
        end
      end
    end
  end
end
