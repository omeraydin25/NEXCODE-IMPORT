# frozen_string_literal: true

module Gitlab
  module Geo
    class HealthCheck
      # Replication health of a secondary fed by logical replication, read from the subscriber catalogs.
      class Logical
        include Gitlab::Utils::StrongMemoize

        NO_SUBSCRIPTION_MESSAGE = 'Geo node has a writable database but no logical replication subscription, ' \
          'so it is not replicating from the primary node.'
        CREATE_SUBSCRIPTION_HINT = 'Create the logical replication subscription with ' \
          'gitlab-rake gitlab:geo:logical_replication:subscription:create'

        # @param health_check [Gitlab::Geo::HealthCheck] owns the pending migrations list, shared with other checks
        def initialize(health_check)
          @health_check = health_check
        end

        def enabled?
          subscriber_status.subscribed?
        end

        def working?
          enabled? && subscriber_status.problems.empty?
        end

        # @return [Integer, nil] largest lag over every subscribed database, or nil if unknown
        def lag_seconds
          subscriber_status.lag_seconds
        rescue ActiveRecord::ActiveRecordError => e
          # Callers such as the read-only banner render on every page; the status post reports the failure.
          Gitlab::ErrorTracking.track_exception(e)
          nil
        end

        # @return [Array<String>] empty when healthy
        def problems
          # Pending migrations come first: until they run, the catalog reads can fail on a missing table, and
          # schema drift is a common cause of the subscription problems after it.
          pending = health_check.pending_migration_databases
          return [pending_migrations_message(pending)] if pending.any?
          return [NO_SUBSCRIPTION_MESSAGE] unless enabled?

          subscriber_status.problems
        end

        def fix_hints
          hints = enabled? ? [] : [CREATE_SUBSCRIPTION_HINT]
          hints + subscriber_status.problems
        end

        def help_page_url
          nil
        end

        def status_fields
          subscriber_status.status_fields
        end

        def subscriber_status
          Gitlab::Geo::LogicalReplication::SubscriberStatus.new
        end
        strong_memoize_attr :subscriber_status

        private

        attr_reader :health_check

        def pending_migrations_message(databases)
          "Databases with pending migrations: #{databases.join(', ')}.\n" \
            "You may have to run `gitlab-rake db:migrate` on the secondary."
        end
      end
    end
  end
end
