# frozen_string_literal: true

module Gitlab
  module Geo
    class HealthCheck
      # Replication health of a secondary whose database is a PostgreSQL standby: streaming or archive recovery.
      class Streaming
        NOT_REPLICATING_MESSAGE = 'Geo node does not appear to be replicating the database from the primary node.'
        SETUP_HINT = 'Follow Geo setup instructions to configure primary and secondary nodes for replication'

        def enabled?
          streaming_replication_enabled? || archive_recovery_replication_enabled?
        end

        def working?
          return streaming_replication_active? if streaming_replication_enabled?

          some_replication_active?
        end

        # @return [Integer, nil] lag of the main database, or nil if replication is disabled
        def lag_seconds
          return unless enabled?

          ApplicationRecord.connection
            .execute(lag_seconds_query)
            .first
            .fetch('replication_lag').to_i
        end

        # @return [Array<String>] empty when healthy
        def problems
          enabled? && !working? ? [NOT_REPLICATING_MESSAGE] : []
        end

        def fix_hints
          [SETUP_HINT]
        end

        def help_page_url
          Rails.application.routes.url_helpers.help_page_url('administration/geo/setup/database.md')
        end

        def status_fields
          {}
        end

        private

        def lag_seconds_query
          <<-SQL.squish
            SELECT CASE
              WHEN pg_last_wal_receive_lsn() = pg_last_wal_replay_lsn()
                THEN 0
              ELSE
                EXTRACT (EPOCH FROM now() - pg_last_xact_replay_timestamp())::INTEGER
              END
              AS replication_lag
          SQL
        end

        def archive_recovery_replication_enabled?
          !streaming_replication_enabled? && some_replication_active?
        end

        def streaming_replication_enabled?
          !ApplicationRecord.connection
            .execute("SELECT * FROM pg_last_wal_receive_lsn() as result")
            .first['result']
            .nil?
        end

        def some_replication_active?
          # Is some sort of replication active?
          !ApplicationRecord.connection
            .execute("SELECT * FROM pg_last_xact_replay_timestamp() as result")
            .first['result']
            .nil?
        end

        def streaming_replication_active?
          # This only works for Postgresql 9.6 and greater
          ApplicationRecord.connection
            .select_values('SELECT pid FROM pg_stat_wal_receiver').first.to_i > 0
        end
      end
    end
  end
end
