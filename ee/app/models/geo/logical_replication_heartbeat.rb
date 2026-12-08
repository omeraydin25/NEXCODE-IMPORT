# frozen_string_literal: true

module Geo
  # A single row the primary refreshes every minute. On a logical replication secondary the row arrives in
  # commit order, so its age bounds how far behind the subscriber is.
  class LogicalReplicationHeartbeat < ApplicationRecord
    self.table_name = 'geo_logical_replication_heartbeats'

    SINGLETON_ID = 1

    # @note Uses the database clock, which the secondary compares against its own database clock.
    def self.beat!
      connection.exec_update(<<~SQL, 'Geo::LogicalReplicationHeartbeat.beat!', [SINGLETON_ID])
        INSERT INTO geo_logical_replication_heartbeats (id, beat_at)
        VALUES ($1, now())
        ON CONFLICT (id) DO UPDATE SET beat_at = EXCLUDED.beat_at
      SQL
    end
  end
end
